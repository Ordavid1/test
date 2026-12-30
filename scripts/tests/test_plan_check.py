"""Each rule, once with a plan it must refuse and once with a plan it must let through.

    python3 -m unittest discover -s scripts/tests
"""

import contextlib
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import plan_check  # noqa: E402
import tf_log  # noqa: E402

SECRET = "value-that-must-not-be-printed"


def resource(kind, after=None, actions=("create",), before=None, unknown=None, name="x", address=None):
    return {"address": address or f"{kind}.{name}", "mode": "managed", "type": kind, "name": name,
            "change": {"actions": list(actions), "before": before, "after": after, "after_unknown": unknown or {}}}


def plan(*resources, expressions=None):
    written = [{"address": key, "expressions": value} for key, value in (expressions or {}).items()]
    return {"format_version": "1.2", "resource_changes": list(resources),
            "configuration": {"root_module": {"resources": written}}}


def rules(document, level="FAIL", **options):
    return sorted({f[2] for f in plan_check.check(document, **options) if f[0] == level})


BUCKET = {"location": "ME-WEST1", "public_access_prevention": "enforced", "uniform_bucket_level_access": True}
MEMBER = "serviceAccount:a@b.iam.gserviceaccount.com"


class Public(unittest.TestCase):
    def test_refused(self):
        for document in (
            plan(resource("google_storage_bucket_iam_member", {"member": "allUsers", "role": "roles/x.viewer"})),
            plan(resource("google_project_iam_binding", {"members": ["allAuthenticatedUsers"], "role": "roles/a"})),
            plan(resource("google_storage_bucket_access_control", {"entity": "allUsers"})),
            plan(resource("google_iam_policy_x_iam_policy", {"policy_data": json.dumps(
                {"bindings": [{"role": "roles/a", "members": ["allUsers"]}]})})),
            plan(resource("google_cloud_run_v2_service", {"invoker_iam_disabled": True})),
            plan(resource("google_storage_bucket_iam_member", {"member": "allUsers"}, actions=("no-op",))),
        ):
            self.assertIn("public-access", rules(document))

    def test_allowed(self):
        document = plan(
            resource("google_storage_bucket_iam_member", {"member": MEMBER, "role": "roles/x.viewer"}),
            resource("google_monitoring_alert_policy", {"filter": 'member="allUsers" OR x'}),
            resource("google_iam_deny_policy", {"denied_principals": ["principalSet://goog/public:all"]}),
            resource("google_storage_bucket_iam_member", None, actions=("delete",), before={"member": "allUsers"}))
        self.assertEqual(rules(document), [])


class Roles(unittest.TestCase):
    def grant(self, role, kind="google_project_iam_member"):
        return rules(plan(resource(kind, {"role": role, "member": MEMBER})))

    def test_refused(self):
        self.assertEqual(self.grant("roles/owner"), ["basic-role"])
        self.assertEqual(self.grant("roles/editor", "google_storage_bucket_iam_member"), ["basic-role"])
        self.assertEqual(self.grant("roles/resourcemanager.projectIamAdmin"), ["admin-role"])
        self.assertEqual(self.grant("roles/iam.securityAdmin", "google_project_iam_binding"), ["admin-role"])

    def test_newer_basic_roles_are_refused(self):
        for role in ("roles/admin", "roles/writer"):
            self.assertEqual(self.grant(role), ["basic-role"])
            self.assertEqual(self.grant(role, "google_storage_bucket_iam_member"), ["basic-role"])

    def test_roles_that_amount_to_control_are_refused_widely(self):
        names = ("iam.serviceAccountTokenCreator", "iam.serviceAccountUser", "iam.serviceAccountOpenIdTokenCreator",
                 "iam.workloadIdentityUser", "iam.serviceAccountAdmin", "iam.serviceAccountKeyAdmin",
                 "iam.workloadIdentityPoolAdmin", "iam.organizationRoleAdmin", "iam.roleAdmin",
                 "resourcemanager.organizationAdmin", "resourcemanager.folderAdmin")
        for name in names:
            for kind in ("google_project_iam_member", "google_folder_iam_binding",
                         "google_organization_iam_member"):
                self.assertEqual(self.grant(f"roles/{name}", kind), ["admin-role"], name)
        policy = json.dumps({"bindings": [{"role": "roles/iam.serviceAccountUser", "members": [MEMBER]}]})
        self.assertEqual(rules(plan(resource("google_project_iam_policy", {"policy_data": policy}))), ["admin-role"])

    def test_the_same_roles_on_one_resource_are_allowed(self):
        for role in ("roles/iam.serviceAccountUser", "roles/iam.workloadIdentityUser",
                     "roles/iam.serviceAccountTokenCreator"):
            self.assertEqual(self.grant(role, "google_service_account_iam_member"), [])
        self.assertEqual(self.grant("roles/iam.roleViewer"), [])
        self.assertEqual(self.grant("roles/iam.serviceAccountViewer"), [])

    def test_custom_roles(self):
        def made(permission, kind="google_project_iam_custom_role"):
            return rules(plan(resource(kind, {"permissions": ["storage.objects.get", permission]})))

        for permission in ("resourcemanager.projects.setIamPolicy", "storage.buckets.setIamPolicy",
                           "iam.serviceAccounts.actAs", "iam.serviceAccounts.getAccessToken",
                           "iam.serviceAccounts.getOpenIdToken", "iam.serviceAccounts.signBlob",
                           "iam.serviceAccounts.signJwt", "iam.serviceAccounts.implicitDelegation",
                           "iam.serviceAccountKeys.create", "iam.roles.update"):
            self.assertEqual(made(permission), ["admin-role"], permission)
            self.assertEqual(made(permission, "google_organization_iam_custom_role"), ["admin-role"], permission)
        self.assertEqual(made("storage.buckets.getIamPolicy"), [])

    def test_allowed(self):
        self.assertEqual(self.grant("roles/logging.logWriter"), [])
        self.assertEqual(self.grant("roles/iam.securityAdmin", "google_storage_bucket_iam_member"), [])
        self.assertEqual(self.grant("roles/owner", "google_project_iam_member_remove"), [])


class BehindTheLoadBalancer(unittest.TestCase):
    door = {"invoker_iam_disabled": True, "ingress": "INGRESS_TRAFFIC_INTERNAL_LOAD_BALANCER",
            "default_uri_disabled": True, "location": "me-west1"}

    def found(self, kind="google_cloud_run_v2_service", **changes):
        return rules(plan(resource(kind, dict(self.door, **changes))))

    def test_refused(self):
        for changes in ({"ingress": "INGRESS_TRAFFIC_ALL"}, {"ingress": "INGRESS_TRAFFIC_INTERNAL_ONLY"},
                        {"ingress": None}, {"default_uri_disabled": False}, {"default_uri_disabled": None}):
            self.assertEqual(self.found(**changes), ["public-access"], changes)
        self.assertEqual(self.found("google_x"), ["public-access"])

    def test_allowed(self):
        self.assertEqual(self.found(), [])


class Unknown(unittest.TestCase):
    change = resource("google_project_iam_member", {"role": "roles/a.viewer"}, unknown={"member": True})

    def test_no_reference_is_refused(self):
        self.assertEqual(rules(plan(self.change)), ["unknown-grant"])

    def test_reference_is_a_warning(self):
        document = plan(self.change, expressions={
            "google_project_iam_member.x": {"member": {"references": ["google_service_account.a.member"]}}})
        self.assertEqual(rules(document), [])
        self.assertEqual(rules(document, "WARN"), ["unknown-until-apply"])

    def test_reference_is_found_inside_modules_and_for_each(self):
        change = resource("google_project_iam_member", {"role": "r"}, unknown={"member": True},
                          address='module.a["k.1"].google_project_iam_member.x["u@x.com"]')
        change["module_address"] = 'module.a["k.1"]'
        document = plan(change)
        document["configuration"]["root_module"]["module_calls"] = {"a": {"module": {"resources": [
            {"address": "google_project_iam_member.x",
             "expressions": {"member": {"references": ["each.value"]}}}]}}}
        self.assertEqual(rules(document), [])

    def test_custom_role_permissions(self):
        for kind in ("google_project_iam_custom_role", "google_organization_iam_custom_role"):
            for after, unknown in (({}, True), ({"permissions": ["storage.objects.get", None]}, [False, True])):
                document = plan(resource(kind, after, unknown={"permissions": unknown}))
                self.assertEqual(rules(document), ["unknown-grant"], kind)
                document = plan(resource(kind, after, unknown={"permissions": unknown}), expressions={
                    f"{kind}.x": {"permissions": {"references": ["var.permissions"]}}})
                self.assertEqual(rules(document), [], kind)
                self.assertEqual(rules(document, "WARN"), ["unknown-until-apply"], kind)

    def test_unknown_elsewhere_does_not_matter(self):
        document = plan(resource("google_service_account", {}, unknown={"member": True}))
        self.assertEqual(rules(document) + rules(document, "WARN"), [])


class Keys(unittest.TestCase):
    def test_refused(self):
        self.assertEqual(rules(plan(resource("google_service_account_key", {}))), ["stored-key"])

    def test_allowed(self):
        self.assertEqual(rules(plan(resource("google_service_account", {}))), [])


class Regions(unittest.TestCase):
    def test_refused(self):
        for document in (
            plan(resource("google_compute_subnetwork", {"region": "europe-west1"})),
            plan(resource("google_x", {"location": "US"})),
            plan(resource("google_x", {"replication": [{"replicas": [{"location": "us-east1"}]}]})),
            plan(resource("google_kms_key_ring", {"location": "global"})),
            plan(resource("google_kms_crypto_key", {"key_ring": "projects/p/locations/us/keyRings/r"})),
            plan(resource("google_x", {"location": "us"}, actions=("update",), before={"location": "me-west1"})),
        ):
            self.assertEqual(rules(document), ["region"])

    def test_allowed(self):
        document = plan(
            resource("google_compute_subnetwork", {"region": "me-west1"}),
            resource("google_x", {"location": "ME-WEST1", "zone": "me-west1-a"}, name="y"),
            resource("google_logging_project_sink", {"location": "global"}),
            resource("google_compute_network", {"name": "n"}),
            resource("google_kms_crypto_key", {"key_ring": "projects/p/locations/me-west1/keyRings/r"}),
            resource("google_x", {"location": "us"}, actions=("update",), before={"location": "us"}, name="old"))
        self.assertEqual(rules(document), [])

    def test_location_id_is_read(self):
        kind = "google_firestore_database"
        self.assertEqual(rules(plan(resource(kind, {"location_id": "nam5"}))), ["region"])
        for place in ("me-west1", "me-west1-a"):
            self.assertEqual(rules(plan(resource(kind, {"location_id": place}))), [], place)

    def test_global_stores_are_refused(self):
        for kind in ("google_logging_project_bucket_config", "google_logging_folder_bucket_config",
                     "google_logging_organization_bucket_config", "google_logging_billing_account_bucket_config",
                     "google_discovery_engine_data_store", "google_dialogflow_cx_agent"):
            self.assertEqual(rules(plan(resource(kind, {"location": "global"}))), ["region"], kind)
            self.assertEqual(rules(plan(resource(kind, {"location": "me-west1"}))), [], kind)

    def test_global_by_nature_is_allowed(self):
        document = plan(
            resource("google_iam_workload_identity_pool", {"location": "global"}),
            resource("google_certificate_manager_certificate", {"location": "global"}),
            resource("google_compute_forwarding_rule", {"region": "me-west1",
                                                        "load_balancing_scheme": "EXTERNAL_MANAGED"}))
        self.assertEqual(rules(document), [])

    def test_secrets(self):
        def secret(replication):
            return rules(plan(resource("google_secret_manager_secret", {"replication": replication})))

        def named(*places):
            return [{"auto": [], "user_managed": [{"replicas": [{"location": p} for p in places]}]}]

        for replication in ([{"auto": [{}], "user_managed": []}], [{"auto": [], "user_managed": []}],
                            [{"user_managed": [{"replicas": []}]}], [], named("me-west1", "us-east1")):
            self.assertEqual(secret(replication), ["region"], replication)
        self.assertEqual(secret(named("me-west1")), [])

    def test_global_load_balancer(self):
        rule, address = "google_compute_global_forwarding_rule", "google_compute_global_address"
        for kind, after in ((rule, {"load_balancing_scheme": "EXTERNAL"}),
                            (rule, {"load_balancing_scheme": "EXTERNAL_MANAGED"}), (rule, {}),
                            (address, {"address_type": "EXTERNAL"}), (address, {})):
            self.assertEqual(rules(plan(resource(kind, after))), ["region"], (kind, after))
        for kind, after in ((rule, {"load_balancing_scheme": "", "target": "all-apis"}),
                            (rule, {"load_balancing_scheme": "", "target": "vpc-sc"}),
                            (rule, {"load_balancing_scheme": "INTERNAL_MANAGED"}),
                            (address, {"address_type": "INTERNAL"})):
            self.assertEqual(rules(plan(resource(kind, after))), [], (kind, after))

    def test_global_is_refused_on_change_only_for_the_worse(self):
        kind = "google_compute_global_address"
        outside, inside = {"address_type": "EXTERNAL"}, {"address_type": "INTERNAL"}
        worse = resource(kind, outside, actions=("update",), before=inside)
        same = resource(kind, outside, actions=("update",), before=outside)
        kept = resource(kind, outside, actions=("no-op",), before=outside)
        self.assertEqual(rules(plan(worse)), ["region"])
        self.assertEqual(rules(plan(same)) + rules(plan(kept)), [])

    def test_other_regions_can_be_given(self):
        self.assertEqual(rules(plan(resource("google_x", {"region": "europe-west1"})), regions=["europe-west1"]), [])


class Buckets(unittest.TestCase):
    def test_refused(self):
        weak = dict(BUCKET, public_access_prevention="inherited", uniform_bucket_level_access=False)
        self.assertEqual(rules(plan(resource("google_storage_bucket", weak))),
                         ["bucket-public-prevention", "bucket-uniform-access"])

    def test_allowed(self):
        self.assertEqual(rules(plan(resource("google_storage_bucket", BUCKET))), [])


class Destroy(unittest.TestCase):
    kinds = ("google_kms_crypto_key", "google_kms_key_ring", "google_storage_bucket",
             "google_logging_project_bucket_config", "google_iam_workload_identity_pool",
             "google_iam_workload_identity_pool_provider", "google_service_account",
             "google_logging_project_sink", "google_logging_folder_sink", "google_logging_organization_sink",
             "google_logging_billing_account_sink", "google_project_iam_audit_config",
             "google_folder_iam_audit_config", "google_organization_iam_audit_config")

    def test_refused(self):
        for kind in self.kinds:
            self.assertEqual(rules(plan(resource(kind, None, actions=("delete",)))), ["kept-resource"])
            after = BUCKET if kind == "google_storage_bucket" else {}
            self.assertEqual(rules(plan(resource(kind, after, actions=("delete", "create")))), ["kept-resource"])

    def test_allowed(self):
        document = plan(resource("google_storage_bucket", None, actions=("delete",)))
        self.assertEqual(rules(document, allow_destroy=["google_storage_bucket.x"]), [])
        self.assertEqual(rules(plan(resource("google_project_service", None, actions=("delete",)))), [])


    protections = ("google_org_policy_policy", "google_resource_manager_lien", "google_logging_metric",
                   "google_monitoring_alert_policy", "google_monitoring_notification_channel",
                   "google_logging_folder_settings", "google_logging_organization_settings")

    def test_removing_a_protection_is_refused_unless_named(self):
        for kind in self.protections:
            for actions in (("delete",), ("delete", "create"), ("forget",)):
                address = f'module.a["b"].{kind}.x[0]'
                document = plan(resource(kind, None if "create" not in actions else {}, actions=actions,
                                         address=address))
                self.assertEqual(rules(document), ["kept-resource"], kind)
                self.assertEqual(rules(document, allow_destroy=[address]), [], kind)

    def test_changing_a_protection_in_place_is_not_refused(self):
        for kind in self.protections:
            self.assertEqual(rules(plan(resource(kind, {}, actions=("update",), before={}))), [], kind)

    def test_forgetting_is_like_deleting(self):
        for actions in (("forget",), ("create", "forget")):
            document = plan(resource("google_logging_project_sink", None, actions=actions))
            self.assertEqual(rules(document), ["kept-resource"])
            self.assertEqual(rules(document, allow_destroy=["google_logging_project_sink.x"]), [])
        self.assertEqual(rules(plan(resource("google_project_service", None, actions=("forget",)))), [])

    def test_a_new_resource_that_replaces_a_forgotten_one_is_still_checked(self):
        document = plan(resource("google_x", {"location": "us"}, actions=("create", "forget")))
        self.assertEqual(rules(document), ["region"])

    def test_summary_counts_forgotten_only_when_there_are_any(self):
        head = plan_check.summary(plan(resource("google_x", None, actions=("forget",))))
        self.assertIn("1 to forget", head[0])
        self.assertEqual(head[1], "  forget google_x.x")
        self.assertNotIn("forget", plan_check.summary(plan(resource("google_x", {})))[0])


class Output(unittest.TestCase):
    def run_main(self, document):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "plan.json"
            path.write_text(document if isinstance(document, str) else json.dumps(document), encoding="utf-8")
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                code = plan_check.main([str(path), "--summary"])
        return code, out.getvalue()

    def test_exit_codes_and_no_values(self):
        code, text = self.run_main(plan(resource("google_x", {"location": SECRET, "note": SECRET})))
        self.assertEqual(code, 1)
        self.assertIn("google_x.x region", text)
        self.assertIn("1 to create", text)
        self.assertNotIn(SECRET, text)
        self.assertEqual(self.run_main(plan())[0], 0)

    def test_unreadable_plans_are_refused(self):
        for document in ("not json " + SECRET, {}, {"format_version": "1.2", "errored": True}):
            code, text = self.run_main(document)
            self.assertEqual(code, 1)
            self.assertNotIn(SECRET, text)

    def test_terraform_log_hides_values(self):
        line = json.dumps({"type": "diagnostic", "diagnostic": {
            "severity": "error", "address": "google_x.x",
            "summary": f'Error creating Thing: googleapi: Error 403: {SECRET}', "detail": SECRET}})
        self.assertEqual(tf_log.describe(line), "error: Error creating Thing (HTTP 403) at google_x.x")
        self.assertIsNone(tf_log.describe(SECRET))
        planned = json.dumps({"type": "outputs", "outputs": {"a": {"value": SECRET}}})
        self.assertIsNone(tf_log.describe(planned))


if __name__ == "__main__":
    unittest.main()
