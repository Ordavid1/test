#!/usr/bin/env python3
"""The hard rules, checked on a Terraform plan before it can merge or be applied.

    terraform show -json tfplan > plan.json
    python3 scripts/plan_check.py plan.json [--region R ...] [--allow-destroy ADDRESS ...] [--summary]

Standard library only. It prints resource addresses and rule names, never attribute values, because the run log
is readable by anyone while the repository is public. Exit 0 when nothing is refused, 1 otherwise.
"""

from __future__ import annotations

import argparse
import json
import re
import sys

DEFAULT_REGIONS = ("me-west1",)

PUBLIC_PRINCIPALS = ("allusers", "allauthenticatedusers", "principalset://goog/public:all")
PUBLIC_ACLS = ("publicread", "publicreadwrite", "authenticatedread", "public-read", "public-read-write",
               "authenticated-read")
# These name a public principal in order to refuse it.
DENYING_TYPES = ("google_iam_deny_policy", "google_org_policy_policy")

IAM_TYPE = re.compile(r"_iam_(member|binding|policy)$")
WIDE_IAM_TYPE = re.compile(r"^google_(project|folder|organization)_iam_(member|binding|policy)$")
# Owner and editor, and Google's newer names for the same breadth.
BASIC_ROLES = ("roles/owner", "roles/editor", "roles/admin", "roles/writer")
# Across a whole project or more, these let the holder act as another identity or change who has access, which
# amounts to full control. On one service account or one resource they are ordinary grants.
ADMIN_ROLE = re.compile(r"(iamadmin|securityadmin)$", re.IGNORECASE)
CONTROL_ROLES = frozenset(role.lower() for role in (
    "roles/iam.serviceAccountTokenCreator", "roles/iam.serviceAccountUser",
    "roles/iam.serviceAccountOpenIdTokenCreator", "roles/iam.workloadIdentityUser",
    "roles/iam.serviceAccountAdmin", "roles/iam.serviceAccountKeyAdmin", "roles/iam.workloadIdentityPoolAdmin",
    "roles/iam.organizationRoleAdmin", "roles/iam.roleAdmin", "roles/resourcemanager.organizationAdmin",
    "roles/resourcemanager.folderAdmin"))
# The same powers, picked one by one into a role of the project's own. Any setIamPolicy counts too.
CUSTOM_ROLE_TYPE = re.compile(r"^google_(project|organization)_iam_custom_role$")
CONTROL_PERMISSIONS = frozenset((
    "iam.serviceAccounts.actAs", "iam.serviceAccounts.getAccessToken", "iam.serviceAccounts.getOpenIdToken",
    "iam.serviceAccounts.signBlob", "iam.serviceAccounts.signJwt", "iam.serviceAccounts.implicitDelegation",
    "iam.serviceAccountKeys.create", "iam.roles.update"))

KEY_TYPES = ("google_service_account_key", "google_storage_hmac_key")
# Losing one of these loses data, evidence or a sign-in that cannot be made again as it was. Without its log
# routing or audit settings, what happens in the meantime is never recorded. A rule, a project's lock against
# deletion or an alert protects as much as they do: once it is gone, the unsafe thing can be done, or goes unseen.
KEPT_TYPES = re.compile(
    r"^google_(kms_crypto_key|kms_key_ring|storage_bucket|logging_(project|folder|organization|billing_account)"
    r"_(bucket_config|sink)|logging_(folder|organization)_settings|logging_metric"
    r"|(project|folder|organization)_iam_audit_config|iam_workload_identity_pool"
    r"|iam_workload_identity_pool_provider|service_account|org_policy_policy|resource_manager_lien"
    r"|monitoring_(alert_policy|notification_channel))$")

LOCATION_KEYS = ("location", "location_id", "region", "locations", "zone")
# What these hold stays where their location says, so "global" is a choice there and not a default: keys, logs,
# and the documents and conversations behind search and chat agents.
STORES_DATA = re.compile(
    r"^google_(kms_key_ring|logging_(project|folder|organization|billing_account)_bucket_config"
    r"|discovery_engine_(data_store|search_engine|chat_engine)|dialogflow_cx_agent)$")
KEY_RING_PATH = re.compile(r"/locations/([^/]+)/keyRings/")
_INDEX = re.compile(r'\[(?:"(?:[^"\\]|\\.)*"|\d+)\]')


def walk(value, key=None):
    """Every string in a value, with the name of the attribute it sits under."""
    if isinstance(value, dict):
        for name, item in value.items():
            yield from walk(item, name)
    elif isinstance(value, list):
        for item in value:
            yield from walk(item, key)
    elif isinstance(value, str):
        yield key, value
        # A whole access policy travels as JSON text.
        if key == "policy_data":
            try:
                yield from walk(json.loads(value))
            except ValueError:
                pass


def is_unknown(marker) -> bool:
    """True when any part of an after_unknown marker is true."""
    if isinstance(marker, dict):
        return any(is_unknown(item) for item in marker.values())
    if isinstance(marker, list):
        return any(is_unknown(item) for item in marker)
    return marker is True


def configured(module: dict, prefix: str = "") -> dict:
    """Address without any index -> the resource as written in the configuration."""
    found = {prefix + r["address"]: r for r in module.get("resources", [])}
    for name, call in module.get("module_calls", {}).items():
        found.update(configured(call.get("module", {}), f"{prefix}module.{name}."))
    return found


def has_reference(expression) -> bool:
    if isinstance(expression, dict):
        return bool(expression.get("references")) or any(has_reference(v) for v in expression.values())
    if isinstance(expression, list):
        return any(has_reference(v) for v in expression)
    return False


def region_allowed(value: str, regions, global_ok: bool) -> bool:
    name = value.strip().lower().rstrip("/").split("/")[-1]
    if name == "global":
        return global_ok
    return any(name == r or re.fullmatch(re.escape(r) + "-[a-z]", name) for r in regions)


def locations_of(resource_type: str, after: dict, regions) -> list:
    """The places a resource names that are not allowed. Sorted, so that two states can be compared."""
    global_ok = not STORES_DATA.match(resource_type)
    outside = []
    for key, text in walk(after):
        ring = KEY_RING_PATH.search(text)
        if ring and not region_allowed(ring.group(1), regions, False):
            outside.append(ring.group(1).lower())
        elif key in LOCATION_KEYS and text and not region_allowed(text, regions, global_ok):
            outside.append(text.lower())
    return sorted(outside)


def global_by_nature(resource_type: str, after: dict) -> bool:
    """True when a resource leaves the allowed regions without naming any place at all."""
    if resource_type == "google_secret_manager_secret":
        # Automatic replication lets Google choose where the copies go. Only named replicas can be checked.
        replication = after.get("replication") or []
        return (any(block.get("auto") or block.get("automatic") for block in replication)
                or not any(managed.get("replicas")
                           for block in replication for managed in block.get("user_managed") or []))
    if resource_type == "google_compute_global_forwarding_rule":
        # Unset means EXTERNAL. An empty scheme is the private path to Google's own APIs, which stays allowed.
        scheme = after.get("load_balancing_scheme")
        return scheme is None or scheme.startswith("EXTERNAL")
    if resource_type == "google_compute_global_address":
        return after.get("address_type") in (None, "", "EXTERNAL")
    return False


def check(plan: dict, regions=DEFAULT_REGIONS, allow_destroy=()) -> list:
    """Return (level, address, rule, text) for every finding. Level is FAIL or WARN."""
    if not isinstance(plan, dict) or "format_version" not in plan:
        return [("FAIL", "-", "unreadable-plan", "this is not the output of `terraform show -json`")]
    if plan.get("errored"):
        return [("FAIL", "-", "unreadable-plan", "the plan stopped with errors, so it is incomplete")]

    regions = tuple(r.lower() for r in regions)
    written = configured(plan.get("configuration", {}).get("root_module", {}))
    findings: list = []

    def add(level, address, rule, text):
        entry = (level, address, rule, text)
        if entry not in findings:
            findings.append(entry)

    for resource in plan.get("resource_changes", []):
        if resource.get("mode", "managed") != "managed":
            continue
        address, kind = resource["address"], resource["type"]
        change = resource["change"]
        actions = change.get("actions", [])
        before, after = change.get("before") or {}, change.get("after") or {}

        # Forgetting leaves it running but unwatched: it drops out of Terraform's state and no later plan sees it.
        if ("delete" in actions or "forget" in actions) and KEPT_TYPES.match(kind) and address not in allow_destroy:
            add("FAIL", address, "kept-resource",
                "is deleted, replaced or forgotten; needs --allow-destroy with this address")
        if actions in (["delete"], ["forget"]):
            continue
        written_now = "create" in actions or "update" in actions

        # Grants are checked on everything that will exist, unchanged resources too: a value that was unknown
        # when it was created is only visible afterwards.
        if kind not in DENYING_TYPES and not kind.endswith("_iam_member_remove"):
            for key, text in walk(after):
                lowered = text.lower()
                if (lowered in PUBLIC_PRINCIPALS or lowered.split(":")[-1] in PUBLIC_PRINCIPALS[:2]
                        or (key == "predefined_acl" and lowered in PUBLIC_ACLS)):
                    add("FAIL", address, "public-access", "grants access to everyone on the internet")
                if key == "role" or IAM_TYPE.search(kind):
                    if lowered in BASIC_ROLES:
                        add("FAIL", address, "basic-role", "grants a basic role (owner, editor, admin or writer)")
                if (key == "role" and WIDE_IAM_TYPE.match(kind)
                        and (lowered in CONTROL_ROLES or ADMIN_ROLE.search(text))):
                    add("FAIL", address, "admin-role",
                        "grants, project wide or wider, a role that can act as others or change who has access")
            # A public site is let through only when the load balancer, with its firewall, is the one way in.
            behind_balancer = (kind == "google_cloud_run_v2_service"
                               and after.get("ingress") == "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER"
                               and after.get("default_uri_disabled") is True)
            if after.get("invoker_iam_disabled") is True and not behind_balancer:
                add("FAIL", address, "public-access", "lets anyone call the service without signing in")
            if CUSTOM_ROLE_TYPE.match(kind) and any(
                    # A permission the apply fills in is null here; the unknown check below deals with it.
                    isinstance(name, str) and (name.endswith(".setIamPolicy") or name in CONTROL_PERMISSIONS)
                    for name in after.get("permissions") or []):
                add("FAIL", address, "admin-role", "defines a role that can act as others or change who has access")

        if not written_now:
            continue

        # What a grant gives and to whom, or what a role of the project's own can do.
        deciding = (("member", "members", "role", "policy_data") if IAM_TYPE.search(kind)
                    else ("permissions",) if CUSTOM_ROLE_TYPE.match(kind) else ())
        if deciding:
            unknown = change.get("after_unknown") or {}
            plain = resource.get("module_address", "")
            plain = _INDEX.sub("", plain + "." if plain else "") + f"{kind}.{resource.get('name', '')}"
            expressions = written.get(plain, {}).get("expressions", {})
            for attribute in deciding:
                if not is_unknown(unknown.get(attribute)):
                    continue
                if has_reference(expressions.get(attribute)):
                    add("WARN", address, "unknown-until-apply",
                        f"{attribute} is filled in by the apply, from another value in the configuration")
                else:
                    add("FAIL", address, "unknown-grant", f"nothing tells what {attribute} will be")

        if kind in KEY_TYPES and "create" in actions:
            add("FAIL", address, "stored-key", "creates a long-lived key; use the short-lived sign-in")

        outside = locations_of(kind, after, regions)
        if outside and ("create" in actions or outside != locations_of(kind, before, regions)):
            add("FAIL", address, "region", "is placed outside the allowed regions")
        if global_by_nature(kind, after) and ("create" in actions or not global_by_nature(kind, before)):
            add("FAIL", address, "region", "is global, or placed wherever Google chooses")

        if kind == "google_storage_bucket":
            if after.get("public_access_prevention") != "enforced":
                add("FAIL", address, "bucket-public-prevention", "bucket does not enforce public access prevention")
            if after.get("uniform_bucket_level_access") is not True:
                add("FAIL", address, "bucket-uniform-access", "bucket does not use uniform access")

    return findings


def summary(plan: dict) -> list:
    """What would change, by address only."""
    names = {("create",): "create", ("update",): "update", ("delete",): "delete",
             ("delete", "create"): "replace", ("create", "delete"): "replace", ("forget",): "forget",
             ("create", "forget"): "forget"}
    changed = []
    for resource in plan.get("resource_changes", []):
        verb = names.get(tuple(resource["change"].get("actions", [])))
        if verb and resource.get("mode", "managed") == "managed":
            changed.append((verb, resource["address"]))
    counts = {verb: sum(1 for v, _ in changed if v == verb) for verb in ("create", "update", "replace", "delete")}
    forgotten = sum(1 for v, _ in changed if v == "forget")
    if forgotten:
        counts["forget"] = forgotten
    head = "Plan: " + ", ".join(f"{number} to {verb}" for verb, number in counts.items()) + "."
    return [head] + [f"  {verb} {address}" for verb, address in changed]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(prog="plan_check.py", description="Check a Terraform plan against the hard rules.")
    parser.add_argument("plan", help="JSON from `terraform show -json`")
    parser.add_argument("--region", action="append", help="allowed region, may be repeated; default me-west1")
    parser.add_argument("--allow-destroy", action="append", default=[], metavar="ADDRESS")
    parser.add_argument("--summary", action="store_true", help="also list the addresses that change")
    args = parser.parse_args(argv)
    try:
        with open(args.plan, encoding="utf-8") as handle:
            plan = json.load(handle)
        findings = check(plan, args.region or DEFAULT_REGIONS, args.allow_destroy)
        lines = summary(plan) if args.summary else []
    except (OSError, ValueError, KeyError, TypeError, AttributeError) as error:
        # Only the kind of error: its message can quote the plan.
        print(f"FAIL - unreadable-plan: {type(error).__name__}")
        return 1
    for line in lines:
        print(line)
    for level, address, rule, text in findings:
        print(f"{level} {address} {rule}: {text}")
    failures = sum(1 for f in findings if f[0] == "FAIL")
    print(f"plan check: {failures} refused, {len(findings) - failures} warnings.")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
