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

    def test_allowed(self):
        self.assertEqual(self.grant("roles/logging.logWriter"), [])
        self.assertEqual(self.grant("roles/iam.securityAdmin", "google_storage_bucket_iam_member"), [])
        self.assertEqual(self.grant("roles/owner", "google_project_iam_member_remove"), [])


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
             "google_iam_workload_identity_pool_provider", "google_service_account")

    def test_refused(self):
        for kind in self.kinds:
            self.assertEqual(rules(plan(resource(kind, None, actions=("delete",)))), ["kept-resource"])
            after = BUCKET if kind == "google_storage_bucket" else {}
            self.assertEqual(rules(plan(resource(kind, after, actions=("delete", "create")))), ["kept-resource"])

    def test_allowed(self):
        document = plan(resource("google_storage_bucket", None, actions=("delete",)))
        self.assertEqual(rules(document, allow_destroy=["google_storage_bucket.x"]), [])
        self.assertEqual(rules(plan(resource("google_project_service", None, actions=("delete",)))), [])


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
