"""Run the real scripts/owner_apply.sh against stand-ins for gcloud, terraform and curl. No Google access.

    python3 -m unittest discover -s scripts/tests
"""

import json
import os
import pty
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
# Put together here so that no address is written in the repository.
EMAIL = "owner" + "@" + "example.com"
ALERTS = "alerts" + "@" + "example.com"
TOKEN = "ya29.token-that-must-not-be-printed"
SECRET = "value-that-must-not-be-printed"
ADMIN, WRITER = "roles/orgpolicy.policyAdmin", "roles/logging.configWriter"

# One program, installed under each name. It logs every call and answers from the scenario.
STUB = r'''
import json, os, signal, sys, time
from pathlib import Path

name, args = Path(sys.argv[0]).name, sys.argv[1:]
box = Path(os.environ["TB_BOX"])
scenario = json.loads((box / "scenario.json").read_text())
entry = {"program": name, "args": args}
if name == "terraform":
    entry["env"] = {k: v for k, v in os.environ.items() if k.startswith(("TF_", "GOOGLE_"))}
with open(box / "calls.jsonl", "a") as log:
    log.write(json.dumps(entry) + "\n")

def out(value):
    print(value if isinstance(value, str) else json.dumps(value))
    sys.exit(0)

def fail(text="ERROR: refused for " + scenario["email"]):
    print(text, file=sys.stderr)
    sys.exit(1)

def option(key):
    return next((a.split("=", 1)[1] for a in args if a.startswith(key + "=")), "")

if name == "curl":
    if "-o" in args:
        Path(args[args.index("-o") + 1]).write_text("not really terraform")
        sys.exit(0)
    sys.stdin.read()
    if scenario["no_answer"]:
        sys.exit(22)
    wanted = json.loads(args[args.index("-d") + 1])["permissions"]
    out({"permissions": [p for p in wanted if p not in scenario["missing"]]})

if name == "sha256sum":
    out(scenario["sha"] + "  " + args[0])

if name == "unzip":
    target = Path(args[args.index("-d") + 1])
    target.mkdir()
    shutil_source = (box / "bin" / "terraform.stub").read_text()
    (target / "terraform").write_text(shutil_source)
    (target / "terraform").chmod(0o755)
    sys.exit(0)

if name.startswith("terraform"):
    words = [a for a in args if not a.startswith("-chdir")]
    if words[0] == "version":
        out("Terraform v" + scenario["terraform_version"])
    if words[0] == "init":
        out("initialised")
    if words[0] == "plan":
        Path(option("-out")).write_text("the plan")
        print(json.dumps({"type": "planned_change", "value": scenario["secret"]}))
        sys.exit(scenario["plan_exit"])
    if words[0] == "show":
        member = "allUsers" if scenario["plan_refused"] else "group:somebody"
        actions = ["create"] if scenario["plan_exit"] == 2 else ["no-op"]
        if scenario["removes"]:
            out({"format_version": "1.2", "resource_changes": [{
                "address": a, "mode": "managed", "type": "google_org_policy_policy", "name": "x",
                "change": {"actions": ["delete"], "before": {}, "after": None}} for a in scenario["removes"]]})
        out({"format_version": "1.2", "resource_changes": [{
            "address": "google_storage_bucket_iam_member.x", "mode": "managed",
            "type": "google_storage_bucket_iam_member", "name": "x",
            "change": {"actions": actions, "after": {"member": member, "role": "roles/x.viewer"}}}]})
    if words[0] == "apply":
        if scenario["interrupt"]:  # what Ctrl-C does: every process of the run gets the signal
            os.killpg(0, getattr(signal, scenario["interrupt"]))
            time.sleep(5)
        if scenario["apply_fails"]:
            print(json.dumps({"type": "diagnostic", "diagnostic": {
                "severity": "error", "summary": "Error creating sink: " + scenario["secret"],
                "detail": scenario["apply_detail"]}}))
            sys.exit(1)
        out("{}")
    fail("unexpected terraform call")

line = " ".join(args)
state = box / "grants.json"
grants = json.loads(state.read_text()) if state.exists() else []
if line.startswith("auth list"):
    out(scenario["account"])
if line.startswith("auth print-access-token"):
    out(scenario["token"])
if line.startswith("projects describe"):
    out({"projectNumber": "123456789012", "parent": {"type": scenario["parent_type"], "id": "222222222222"}})
if line.startswith("resource-manager folders describe"):
    out("organizations/333333333333")
if line.startswith("billing projects describe"):
    paid = args[3] == "test-519219" or scenario["billing"]
    out({"billingEnabled": paid, "billingAccountName": "billingAccounts/AAAA-BBBB" if paid else ""})
if line.startswith(("billing projects link", "services enable", "storage buckets update", "storage buckets delete")):
    out("")
if line.startswith("storage buckets describe"):
    if scenario["bucket_owner"]:
        out({"projectNumber": scenario["bucket_owner"]})
    fail("ERROR: not found")
if line.startswith("storage buckets create"):
    if "must-fail" not in line:
        out("")
    if scenario["outside"] == "created":
        out("")
    if scenario["outside"] == "broken":
        fail("HTTPError 503: try later")
    rule = "resourceLocations" if scenario["outside"] == "refused" else "restrictNonCmekServices"
    fail("HTTPError 412: request violates constraint 'constraints/gcp.%s'" % rule)
if line.startswith("organizations get-iam-policy"):
    member = "user:" + scenario["email"]
    held = [{"role": r, "members": [member]} for r in scenario["held"]]
    given = [{"role": g["role"], "members": [member], "condition": {"expression": g["expression"]}}
             for g in grants]
    out({"bindings": held + given})
if line.startswith("organizations add-iam-policy-binding"):
    condition = option("--condition")
    grants.append({"role": option("--role"), "expression": condition[len("expression="):].split(",title=")[0]})
    state.write_text(json.dumps(grants))
    out("")
if line.startswith("organizations remove-iam-policy-binding"):
    if scenario["remove_fails"]:
        fail()
    state.write_text(json.dumps([g for g in grants if g["role"] != option("--role")]))
    out("")
if line.startswith("storage cp"):
    source, target = [a for a in args[2:] if not a.startswith("--")]
    if target.startswith("gs://"):
        (box / "uploaded").write_text(Path(source).read_text())
    else:
        Path(target).write_text(scenario["stored"])
    sys.exit(0)
if line.startswith("org-policies list"):
    out([{"constraint": "constraints/iam.disableServiceAccountKeyCreation"},
         {"name": "folders/222222222222/policies/gcp.resourceLocations"}])
if line.startswith("org-policies describe"):
    if args[2] == "gcp.resourceLocations":
        out({"spec": {"rules": [{"values": {"allowedValues": scenario["locations"]}}]}})
    out({"spec": {"rules": [{"enforce": True}]}})
if line.startswith("projects list"):
    out("security-519219\ntest-519219")
if line.startswith("storage ls"):
    if "/settings/" in args[2]:
        if scenario["settings_error"]:
            fail("ERROR: HTTPError 403: " + scenario["email"] + " has no access")
        if scenario["stored"] is None:
            fail("ERROR: (gcloud.storage.ls) One or more URLs matched no objects.")
    out("")
if line.startswith("logging read"):
    out("projects/test-519219/logs/x" if scenario["log_arrived"] else "")
fail("unexpected gcloud call: " + line)
'''

DEFAULTS = {
    "account": EMAIL, "email": EMAIL, "token": TOKEN, "secret": SECRET, "parent_type": "folder", "billing": True,
    "bucket_owner": "", "held": [], "remove_fails": False, "settings_error": False, "removes": [], "terraform_version": "1.13.5",
    "sha": "0" * 64, "plan_exit": 2, "plan_refused": False, "apply_fails": False, "outside": "refused",
    "locations": ["in:me-west1-locations"], "log_arrived": True,
    "stored": 'security_contact_email = "%s"\nnotification_email = "%s"\n' % (ALERTS, ALERTS), "interrupt": "",
    "missing": [], "no_answer": False, "apply_detail": "",
}


def run_on_terminal(command, typed, **options):
    """Run with a real terminal as the keyboard. `typed` is a list of (words on screen, keys then typed); the first
    entry may have no words, for keys typed before the script has asked anything. Returns the exit code and output."""
    master, slave = pty.openpty()
    steps, seen, shown = list(typed), b"", 0
    try:
        if steps and not steps[0][0]:
            os.write(master, steps.pop(0)[1].encode())
        done = subprocess.Popen(command, stdin=slave, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                start_new_session=True, **options)
        deadline = time.monotonic() + 60
        try:
            while True:
                if not select.select([done.stdout], [], [], max(0, deadline - time.monotonic()))[0]:
                    raise AssertionError("the script hangs after: " + seen.decode(errors="replace"))
                chunk = os.read(done.stdout.fileno(), 4096)
                if not chunk:
                    break
                seen += chunk
                while steps and steps[0][0].encode() in seen[shown:]:
                    words, keys = steps.pop(0)
                    shown = seen.index(words.encode(), shown) + len(words)
                    os.write(master, keys.encode())
            return done.wait(timeout=10), seen.decode(errors="replace")
        finally:
            done.kill()
            done.wait()
            done.stdout.close()
    finally:
        os.close(master)
        os.close(slave)


class Run(unittest.TestCase):
    def run_script(self, answers="yes\nyes\nyes\n", arguments=(), terminal=None, **changes):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        box = self.box = Path(folder.name)
        repo = box / "repo"
        (repo / "scripts").mkdir(parents=True)
        (repo / "envs" / "security").mkdir(parents=True)
        for name in ("owner_apply.sh", "plan_check.py", "tf_log.py"):
            shutil.copy(SCRIPTS / name, repo / "scripts" / name)
        for name in changes.pop("files", ()):
            (repo / "envs" / "security" / name).write_text("lock_log_bucket = false\n")
        tools, temporary = box / "bin", box / "tmp"
        tools.mkdir()
        temporary.mkdir()
        (tools / "python3").symlink_to(sys.executable)
        source = f"#!{sys.executable}\n{STUB}"
        names = ["gcloud", "curl", "terraform", "terraform.stub"]
        if changes.get("terraform_version", "1.13.5") != "1.13.5":
            names += ["sha256sum", "unzip"]
        for name in names:
            (tools / name).write_text(source)
            (tools / name).chmod(0o755)
        (box / "scenario.json").write_text(json.dumps({**DEFAULTS, **changes}))
        environment = {"PATH": f"{tools}:/usr/bin:/bin", "TB_BOX": str(box), "TB_WAIT_SECONDS": "0",
                       "TMPDIR": str(temporary), "HOME": str(box), "TF_LOG": "trace",
                       "TF_VAR_lock_log_bucket": "false", "TF_CLI_ARGS_show": "-no-color"}
        command = [os.environ.get("TB_TEST_BASH", "bash"), str(repo / "scripts" / "owner_apply.sh"), *arguments]
        if terminal is None:
            done = subprocess.run(command, input=answers, env=environment, capture_output=True, text=True, timeout=60,
                                  start_new_session=True)
            self.code, self.output = done.returncode, done.stdout + done.stderr
        else:
            self.code, self.output = run_on_terminal(command, terminal, env=environment)
        log = box / "calls.jsonl"
        self.calls = [json.loads(x) for x in log.read_text().splitlines()] if log.exists() else []
        # Whatever happens: nothing secret on screen or on a command line, and the private folder is gone.
        for hidden in (TOKEN, EMAIL, ALERTS, SECRET):
            self.assertNotIn(hidden, self.output)
        self.assertNotIn(TOKEN, json.dumps([c["args"] for c in self.calls]))
        self.assertEqual(list(temporary.iterdir()), [], "the private folder was left behind")
        return self.output

    def lines(self, start, program="gcloud"):
        return [" ".join(c["args"]) for c in self.calls
                if c["program"] == program and " ".join(c["args"]).startswith(start)]

    def terraform(self, verb):
        return [c for c in self.calls if c["program"].startswith("terraform") and verb in c["args"]]

    def left_granted(self):
        state = self.box / "grants.json"
        return json.loads(state.read_text()) if state.exists() else []

    def assert_no_change(self):
        for start in ("services enable", "storage buckets create", "storage buckets update",
                      "billing projects link", "organizations add-iam-policy-binding"):
            self.assertEqual(self.lines(start), [], start)
        self.assertEqual(self.terraform("apply"), [])

    def test_all_yes(self):
        output = self.run_script()
        self.assertEqual(self.code, 0, output)
        self.assertNotIn("NOT YET", output)
        self.assertEqual(output.strip().splitlines()[-1], "Done. Copy everything above and paste it in the chat.")
        everything = [" ".join(c["args"]) for c in self.calls]
        order = [next(i for i, x in enumerate(everything) if part in x) for part in (
            "projects describe", "testIamPermissions", "services enable", "storage buckets create", "add-iam-policy-binding",
            "orgpolicy.policies.create", "storage cp", " init ", " plan ", " show ", " apply ", "org-policies describe",
            "must-fail", "logging read", "remove-iam-policy-binding")]
        self.assertEqual(order, sorted(order))
        planned = next(a for a in self.terraform("plan")[0]["args"] if a.startswith("-out="))[5:]
        self.assertEqual(self.terraform("show")[0]["args"][-1], planned)
        self.assertEqual(self.terraform("apply")[0]["args"][-1], planned)
        self.assertIn("-backend-config=bucket=security-519219-tf-state", self.terraform("init")[0]["args"])
        self.assertIn("-lockfile=readonly", self.terraform("init")[0]["args"])
        added, removed = self.lines("organizations add-iam"), self.lines("organizations remove-iam")
        self.assertEqual([x.replace("add-iam", "remove-iam") for x in added], removed)
        self.assertEqual(len(added), 2)
        self.assertIn('--condition=expression=request.time < timestamp("', added[0])
        self.assertIn(",title=tb-owner-apply", added[0])
        self.assertEqual(self.left_granted(), [])
        for call in self.calls:
            if call["program"] == "gcloud" and call["args"][:2] != ["auth", "list"]:
                self.assertIn(f"--account={EMAIL}", call["args"])
        settings = self.box / "repo" / "envs" / "security" / "owner.auto.tfvars"
        self.assertEqual(settings.stat().st_mode & 0o777, 0o600)

    def test_terraform_gets_the_values(self):
        self.run_script()
        args = self.terraform("plan")[0]["args"]
        given = dict(a[len("-var="):].split("=", 1) for a in args if a.startswith("-var="))
        self.assertEqual(json.loads(given.pop("existing_rules")),
                         ["gcp.resourceLocations", "iam.disableServiceAccountKeyCreation"])
        self.assertEqual(given, {"project_number": "123456789012", "folder_id": "222222222222",
                                 "organization_id": "333333333333"})
        env = self.terraform("plan")[0]["env"]
        self.assertEqual(env["GOOGLE_OAUTH_ACCESS_TOKEN"], TOKEN)
        self.assertEqual([k for k in env if k.startswith(("TF_LOG", "TF_VAR", "TF_CLI"))], [])
        self.assertEqual([a for a in self.terraform("apply")[0]["args"] if a.startswith("-var")], [])

    def test_account_option(self):
        other = "second" + "@" + "example.com"
        self.run_script(arguments=("--account", other))
        self.assertEqual(self.lines("auth list"), [])
        self.assertIn(f"--account={other}", self.lines("projects describe")[0])

    def test_nobody_signed_in(self):
        self.run_script(account="")
        self.assertEqual(self.code, 1)
        self.assertIn("gcloud auth login", self.output)
        self.assert_no_change()

    def test_no_to_billing(self):
        output = self.run_script(answers="no\n", billing=False)
        self.assertEqual(self.code, 1)
        self.assertIn("same billing account as Test", output)
        self.assert_no_change()

    def test_yes_to_billing(self):
        self.run_script(answers="yes\nyes\nyes\n", billing=False)
        self.assertEqual(self.code, 0, self.output)
        self.assertIn("--billing-account=AAAA-BBBB", self.lines("billing projects link")[0])

    def test_no_to_first_change(self):
        for answer in ("no\n", "y\n", ""):
            self.run_script(answers=answer)
            self.assertEqual(self.code, 1)
            self.assert_no_change()
            self.assertEqual(self.terraform("plan"), [])

    def test_no_to_apply(self):
        self.run_script(answers="yes\nno\n")
        self.assertEqual(self.code, 1)
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(self.lines("org-policies describe"), [])
        self.assertEqual(len(self.lines("organizations remove-iam")), 2)
        self.assertEqual(self.left_granted(), [])

    def test_plan_refused(self):
        output = self.run_script(plan_refused=True)
        self.assertEqual(self.code, 1)
        self.assertIn("FAIL google_storage_bucket_iam_member.x public-access", output)
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(self.left_granted(), [])

    def test_plan_fails(self):
        self.run_script(plan_exit=1)
        self.assertEqual(self.code, 1)
        self.assertEqual(self.terraform("show"), [])
        self.assertEqual(self.left_granted(), [])

    def test_apply_fails(self):
        output = self.run_script(apply_fails=True)
        self.assertEqual(self.code, 1)
        self.assertIn("error: Error creating sink", output)
        self.assertIn("Run this script again", output)
        self.assertEqual(len(self.lines("organizations remove-iam")), 2)
        self.assertEqual(self.left_granted(), [])

    def test_interrupted_during_apply(self):
        for name in ("SIGINT", "SIGTERM", "SIGHUP"):
            output = self.run_script(interrupt=name)
            self.assertNotIn(self.code, (0, 1), name)
            self.assertIn("Running this script again continues", output)
            self.assertEqual(len(self.lines("organizations remove-iam")), 2, name)
            self.assertEqual(self.left_granted(), [])

    def test_not_organization_administrator(self):
        for missing in ("resourcemanager.organizations.setIamPolicy", "resourcemanager.folders.setIamPolicy"):
            output = self.run_script(missing=[missing], billing=False)
            self.assertEqual(self.code, 1)
            self.assertIn("must be Organization Administrator", output)
            self.assertNotIn("Type yes", output)
            self.assert_no_change()

    def test_rights_cannot_be_checked(self):
        output = self.run_script(no_answer=True)
        self.assertIn("could not check this sign-in's rights", output)
        self.assert_no_change()

    def test_refused_by_the_key_rule(self):
        output = self.run_script(outside="key rule")
        self.assertEqual(self.code, 0, output)
        self.assertIn("ok Google refused a bucket outside Israel (rule: gcp.restrictNonCmekServices)", output)

    def test_warns_before_the_apply(self):
        output = self.run_script(answers="yes\nno\n")
        warning = output.index("3-minute pause")
        self.assertLess(warning, output.index("Type yes to make exactly these changes"))
        self.assertIn("alert e-mails", output)

    def test_metric_not_there_yet(self):
        output = self.run_script(apply_fails=True, apply_detail="Error 404: Cannot find metric(s) that match")
        self.assertEqual(self.code, 1)
        self.assertIn("again in 10 minutes", output)
        self.assertEqual(self.left_granted(), [])
        self.assertNotIn("10 minutes", self.run_script(apply_fails=True))

    def test_nothing_to_change(self):
        output = self.run_script(answers="yes\n", plan_exit=0)
        self.assertEqual(self.code, 0, output)
        self.assertIn("ok nothing to change", output)
        self.assertEqual(self.terraform("apply"), [])

    def test_parent_is_not_a_folder(self):
        self.run_script(parent_type="organization")
        self.assertEqual(self.code, 1)
        self.assertIn("not inside a folder", self.output)
        self.assert_no_change()

    def test_download_with_wrong_checksum(self):
        output = self.run_script(terraform_version="1.5.0")
        self.assertEqual(self.code, 1)
        self.assertIn("does not match its checksum", output)
        self.assertEqual(self.lines("-fsSL", "curl")[0].count("releases.hashicorp.com/terraform/1.13.5/"), 1)
        self.assertEqual([c for c in self.calls if c["program"] == "unzip"], [])
        self.assert_no_change()

    @unittest.skipUnless(os.uname().sysname == "Linux" and os.uname().machine == "x86_64", "one platform is enough")
    def test_download_with_right_checksum(self):
        self.run_script(terraform_version="1.5.0",
                        sha="0dbe3fcc268eb670801af6a6456799d1ae26e72e73797f6c6167e18aafd1fd9a")
        # The unpacked stand-in is used from the private folder, not the old one on the PATH.
        self.assertEqual(len([c for c in self.calls if c["program"] == "unzip"]), 1)
        self.assertEqual(len(self.terraform("plan")), 1)

    def test_rights_held_for_good(self):
        self.run_script(held=[ADMIN, WRITER])
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual(self.lines("organizations add-iam"), [])
        self.assertEqual(self.lines("organizations remove-iam"), [])

    def test_one_right_held_for_good(self):
        self.run_script(held=[ADMIN])
        self.assertEqual(len(self.lines("organizations add-iam")), 1)
        self.assertIn(WRITER, self.lines("organizations remove-iam")[0])
        self.assertEqual(len(self.lines("organizations remove-iam")), 1)

    def test_rights_cannot_be_removed(self):
        output = self.run_script(remove_fails=True)
        self.assertIn("they end by themselves at", output)

    def test_bucket_of_someone_else(self):
        self.run_script(bucket_owner="999999999999")
        self.assertEqual(self.code, 1)
        self.assertEqual(self.lines("storage buckets update"), [])
        self.assertEqual(self.lines("organizations add-iam"), [])

    def test_second_run_keeps_the_bucket(self):
        self.run_script(bucket_owner="123456789012")
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual([x for x in self.lines("storage buckets create") if "tf-state" in x], [])

    def settings(self):
        return (self.box / "repo" / "envs" / "security" / "owner.auto.tfvars").read_text()

    def assert_test_bucket_not_read(self):
        for call in self.calls:
            line = " ".join(call["args"])
            if "gs://test-519219" in line:
                self.assertTrue(line.startswith("storage ls gs://test-519219-tf-state --project="), line)

    def test_stored_settings_are_used(self):
        stored = f'# who is told\n\n// twice\nsecurity_contact_email="{ALERTS}"\r\nnotification_email = "{ALERTS}"\n'
        self.run_script(stored=stored)
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual(self.settings().replace("\r", ""), stored.replace("\r", ""))
        self.assertNotIn("signed in with", self.output)
        self.assertFalse((self.box / "uploaded").exists())
        self.assert_test_bucket_not_read()

    def test_stored_settings_with_anything_else_stop(self):
        good = f'security_contact_email = "{ALERTS}"\nnotification_email = "{ALERTS}"\n'
        for stored in (good + "lock_log_bucket = false\n", good + 'folder_id = "1"\n', good + good,
                       good.splitlines()[0], good.replace(f'"{ALERTS}"', f'"{ALERTS}" , x = 1', 1),
                       good.replace(ALERTS, "${var.project_id}", 1), "/*\n" + good + "*/\n", ""):
            output = self.run_script(stored=stored)
            self.assertEqual(self.code, 1, stored)
            self.assertIn("exactly the two alert address lines", output)
            self.assertEqual(self.terraform("plan"), [])
            self.assertEqual(self.left_granted(), [])

    def test_yes_uses_the_signed_in_address(self):
        output = self.run_script(answers="yes\nyes\nyes\n", stored=None)
        self.assertEqual(self.code, 0, output)
        self.assertIn("address you are signed in with", output)
        expected = f'security_contact_email = "{EMAIL}"\nnotification_email     = "{EMAIL}"\n'
        self.assertEqual((self.box / "uploaded").read_text(), expected)
        self.assertEqual(self.settings(), expected)
        upload = self.lines("storage cp")[0]
        self.assertIn("gs://security-519219-tf-state/settings/owner.auto.tfvars", upload)
        order = [" ".join(c["args"]) for c in self.calls]
        self.assertLess(order.index(upload), next(i for i, x in enumerate(order) if " plan " in x))
        self.assert_test_bucket_not_read()

    def test_keys_typed_ahead_are_never_an_answer(self):
        # Stray keys before each question, and answers typed for questions that are not on the screen yet.
        output = self.run_script(stored=None, terminal=[
            ("", "]"), ("Type yes to go on:", "yes\nno\n]"), ("or no to give another:", "no\n]" ),
            ("Which e-mail address", ALERTS + "\nyes\n]"), ("Type yes to make exactly these changes:", "yes\n")])
        self.assertEqual(self.code, 0, output)
        self.assertEqual(len(self.terraform("apply")), 1)
        self.assertNotIn("that answer was not it", output)

    def test_an_answer_that_is_not_yes_says_so(self):
        output = self.run_script(answers="]yes\n")
        self.assertIn("Only the word yes goes on", output)
        self.assert_no_change()

    def test_another_address_is_typed(self):
        output = self.run_script(answers=f"yes\nno\n{ALERTS}\nyes\n", stored=None)
        self.assertEqual(self.code, 0, output)
        self.assertIn("not shown", output)
        self.assertIn(f'notification_email     = "{ALERTS}"', (self.box / "uploaded").read_text())

    def test_service_account_is_not_offered(self):
        robot = "robot" + "@" + "made-up.iam.gserviceaccount.com"
        output = self.run_script(answers=f"yes\n{ALERTS}\nyes\n", stored=None, account=robot)
        self.assertEqual(self.code, 0, output)
        self.assertNotIn("signed in with", output)
        self.assertNotIn(robot, output)

    def test_bad_address(self):
        self.run_script(answers=f'yes\nno\n"{ALERTS}"\n', stored=None)
        self.assertEqual(self.code, 1)
        self.assertEqual(self.terraform("plan"), [])
        self.assertFalse((self.box / "uploaded").exists())
        self.assertEqual(self.left_granted(), [])

    def test_another_error_does_not_replace_the_settings(self):
        output = self.run_script(settings_error=True)
        self.assertEqual(self.code, 1)
        self.assertIn("could not look for the alert settings", output)
        self.assertNotIn("signed in with", output)
        self.assertEqual(self.lines("storage cp"), [])

    def test_other_settings_files_are_refused(self):
        for name in ("zz.auto.tfvars", ".zz.auto.tfvars", "zz.auto.tfvars.json", "terraform.tfvars.json"):
            output = self.run_script(files=[name])
            self.assertEqual(self.code, 1, name)
            self.assertIn("unexpected settings file", output)
            self.assert_no_change()

    def test_removal_needs_naming(self):
        removed = ['module.a.google_org_policy_policy.list["gcp.resourceLocations"]',
                   "module.b.google_org_policy_policy.x[0]"]
        output = self.run_script(removes=removed)
        self.assertEqual(self.code, 1)
        self.assertIn("kept-resource", output)
        self.assertIn("--allow-destroy", output)
        self.assertEqual(self.terraform("apply"), [])
        self.run_script(removes=removed, arguments=("--allow-destroy", removed[0]))
        self.assertEqual(self.code, 1)
        output = self.run_script(removes=removed,
                                 arguments=("--allow-destroy", removed[0], "--allow-destroy", removed[1]))
        self.assertEqual(self.code, 0, output)
        self.assertEqual(len(self.terraform("apply")), 1)

    def test_usage(self):
        for arguments in (("--allow-destroy",), ("--nonsense",)):
            self.run_script(arguments=arguments)
            self.assertEqual(self.code, 1)
            self.assertIn("--allow-destroy", self.output)
            self.assertEqual(self.calls, [])

    def test_bucket_outside_israel_is_made(self):
        output = self.run_script(outside="created")
        self.assertEqual(self.code, 1)
        self.assertIn("NOT YET a bucket outside Israel", output)
        made = [x for x in self.lines("storage buckets create") if "must-fail" in x]
        deleted = self.lines("storage buckets delete")
        self.assertEqual(made[0].split()[3], deleted[0].split()[3])
        self.assertIn("10 minutes", output)

    def test_bucket_attempt_fails_for_another_reason(self):
        output = self.run_script(outside="broken")
        self.assertEqual(self.code, 1)
        self.assertIn("NOT YET could not check", output)

    def test_wrong_location_and_no_log_yet(self):
        output = self.run_script(locations=["in:me-west1-locations", "in:eu-locations"], log_arrived=False)
        self.assertEqual(self.code, 1)
        self.assertIn("NOT YET test-519219 does not show gcp.resourceLocations", output)
        self.assertIn("ok security-519219 enforces storage.publicAccessPrevention", output)
        self.assertIn("NOT YET no log entry", output)
        self.assertEqual(self.left_granted(), [])


if __name__ == "__main__":
    unittest.main()
