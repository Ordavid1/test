"""Run the real scripts/owner_service.sh against stand-ins for gcloud, docker, terraform, curl and the licence tool.
No Google access and no Docker.

    python3 -m unittest discover -s scripts/tests
"""

import json
import os
import pty
import re
import select
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from pathlib import Path

SCRIPTS = Path(__file__).resolve().parents[1]
# Put together here so that no address, id or key is written in the repository.
EMAIL = "owner" + "@" + "example.com"
ALERTS = "alerts" + "@" + "example.com"
TOKEN = "ya29.token-that-must-not-be-printed"
SECRET = "value-that-must-not-be-printed"
KEY = "tbk_" + "owner-test_" + "k" * 43
CLIENT = "0-madeup.apps.googleusercontent.com"  # the script asks for digits, a dash, then letters
PUBLIC_KEY = "-----BEGIN PUBLIC KEY-----\nMHYwEAYHKoZIzj0CAQYF\n-----END PUBLIC KEY-----\n"
DIGEST = "sha256:" + "a" * 64
STORED = 'security_contact_email = "%s"\nnotification_email     = "%s"\n' % (ALERTS, ALERTS)
LOAD, ARMOR = "roles/compute.loadBalancerAdmin", "roles/compute.securityAdmin"

# One program, installed under each name. It logs every call and answers from the scenario.
STUB = r'''
import json, os, signal, sys, time
from pathlib import Path

name, args = Path(sys.argv[0]).name, sys.argv[1:]
if name == "python3":
    if args[:2] != ["-m", "venv"]:
        os.execv(sys.executable, [sys.executable, *args])
if name == "python":  # the interpreter inside the virtual environment
    name = "venv-python"
box = Path(os.environ["TB_BOX"])
scenario = json.loads((box / "scenario.json").read_text())
entry = {"program": name, "args": args}
if name in ("terraform", "venv-python"):
    entry["env"] = {k: v for k, v in os.environ.items() if k.startswith(("TF_", "GOOGLE_", "USER_PROJECT_", "PYTHON"))}
with open(box / "calls.jsonl", "a") as log:
    log.write(json.dumps(entry) + "\n")

def out(value=""):
    if value != "":
        print(value if isinstance(value, str) else json.dumps(value))
    sys.exit(0)

def fail(text="ERROR: refused for " + scenario["email"]):
    print(text, file=sys.stderr)
    sys.exit(1)

def option(key):
    return next((a.split("=", 1)[1] for a in args if a.startswith(key + "=")), "")

def kept(file, default):
    path = box / file
    return json.loads(path.read_text()) if path.exists() else default

def keep(file, value):
    (box / file).write_text(json.dumps(value))

def broken():  # Terraform failing, with an error text that quotes what must not reach the screen
    detail = "\n".join([
        'Get "https://example.invalid/v1?user=%s": write: broken pipe' % scenario["email"].replace("@", "%40"),
        "signed in as %s with %s" % (scenario["email"], scenario["token"]),
        "key %s client %s file %s/x" % (scenario["key"], scenario["client"], os.environ["HOME"]),
        "x " * 400 + "the-far-end"])
    print(json.dumps({"type": "diagnostic", "diagnostic": {
        "severity": "error", "summary": "Error when reading or editing KMSKeyRing", "detail": detail}}))
    sys.exit(1)

def install(target, source):
    target.write_text((box / "bin" / source).read_text())
    target.chmod(0o755)

if name == "python3":
    if scenario["pip_fails"] == "venv":
        fail("Error: ensurepip is not available")
    (Path(args[2]) / "bin").mkdir(parents=True)
    install(Path(args[2]) / "bin" / "pip", "pip.stub")
    install(Path(args[2]) / "bin" / "python", "venv-python")
    out()

if name == "pip":
    if scenario["pip_fails"]:
        fail("ERROR: no matching distribution")
    out()

if name == "venv-python":
    words = args[2:]
    record = box / "licence"
    address = words[words.index("--address") + 1]
    if words[0] == "new-licence":
        if scenario["admin_refused"]:
            fail("google.api_core.exceptions.Forbidden: 403 %s does not have storage.objects.create access" % address)
        if record.exists():
            fail("Licence owner-test already exists.")
        record.write_text("made")
        print("Licence owner-test for Owner (test) created on the paid plan.")
        print("The key below is shown once and is not stored. Send it to the customer over a private channel.")
        print(scenario["key"])
        if scenario["address_taken"]:
            fail("That address is filed with licence other. Remove it there first. Nothing was changed.")
        print("Whoever signs in with Google as %s now has licence owner-test." % address)
        out()
    if words[0] == "add-address":
        if scenario["address_taken"]:
            fail("That address is filed with licence other. Remove it there first. Nothing was changed.")
        out("Whoever signs in with Google as %s now has licence owner-test." % address)
    fail("unexpected licence command")

if name == "curl":
    if "-o" in args:
        Path(args[args.index("-o") + 1]).write_text("not really terraform")
        sys.exit(0)
    sys.stdin.read()
    if scenario["no_answer"]:
        sys.exit(22)
    wanted = json.loads(args[args.index("-d") + 1])["permissions"]
    on_account = "iam.googleapis.com" in args[-1]
    given = kept("grants.json", [])
    covered = {"roles/compute.loadBalancerAdmin": ("compute.addresses.", "compute.forwardingRules.",
                   "compute.regionBackendServices.", "compute.regionUrlMaps.", "compute.regionSslPolicies.",
                   "compute.regionTarget", "compute.regionNetworkEndpointGroups."),
               "roles/compute.securityAdmin": ("compute.regionSecurityPolicies.",),
               "roles/iam.serviceAccountUser": ("iam.serviceAccounts.actAs",)}
    starts = tuple(p for g in given for p in covered.get(g["role"], ()))
    out({"permissions": [p for p in wanted if p not in scenario["missing"] or (starts and p.startswith(starts))]})

if name == "sha256sum":
    out(scenario["sha"] + "  " + args[0])

if name == "unzip":
    target = Path(args[args.index("-d") + 1])
    target.mkdir()
    install(target / "terraform", "terraform.stub")
    sys.exit(0)

if name == "docker":
    words = args[2:] if args[0] == "--config" else args
    keep("engines.json", kept("engines.json", []) + [[words[0], os.environ.get("DOCKER_HOST", ""),
                                                       os.environ.get("DOCKER_CONTEXT", "")]])
    if words[0] == "context":
        # The private folder knows no contexts: only the user's own settings do.
        if args[0] == "--config" or not scenario["context_host"]:
            fail("context not found")
        out(scenario["context_host"])
    if words[0] == "info":
        if scenario["docker_down"]:
            fail("Cannot connect to the Docker daemon")
        out("ok")
    if words[0] == "build":
        # What the image would keep: the service runs as its own user and has to read every file.
        top = Path(args[-1])
        keep("modes.json", sorted({oct(p.stat().st_mode & 0o777) for p in [top, *top.rglob("*")]}))
        if scenario["build_fails"]:
            fail("ERROR: failed to solve: the knowledge base is not consistent; asked by " + scenario["email"])
        out("built")
    if words[0] == "login":
        keep("login.json", sys.stdin.read())
        out("Login Succeeded")
    if words[0] == "push":
        if scenario["push_fails"]:
            fail("denied: " + scenario["token"])
        out("pushed")
    fail("unexpected docker call")

if name.startswith("terraform"):
    words = [a for a in args if not a.startswith("-chdir")]
    if words[0] == "version":
        out("Terraform v" + scenario["terraform_version"])
    if words[0] == "init":
        out("initialised")
    if words[0] == "plan":
        Path(option("-out")).write_text("the plan")
        print(json.dumps({"type": "planned_change", "value": scenario["secret"]}))
        tries = kept("plans.json", 0) + 1
        keep("plans.json", tries)
        if (scenario["plan_fails"] or tries <= scenario["plan_failures"]
                or (scenario["after_plan_fails"] and (box / "applied").exists())):
            broken()
        sys.exit(2 if not (box / "applied").exists() else 0)
    if words[0] == "show":
        member = "allUsers" if scenario["plan_refused"] else "user:" + scenario["email"]
        actions = ["no-op"] if (box / "applied").exists() else ["create"]
        image = kept("deployed.json", "placeholder")
        if scenario["apply_would_revert"]:
            image = "placeholder"
        out({"format_version": "1.2", "resource_changes": [
            {"address": 'module.x.google_storage_bucket_iam_member.records_write["owner"]', "mode": "managed",
             "type": "google_storage_bucket_iam_member", "name": "records_write",
             "change": {"actions": actions, "after": {"member": member, "role": "roles/storage.objectUser"}}},
            {"address": "module.x.google_cloud_run_v2_service.this", "mode": "managed",
             "type": "google_cloud_run_v2_service", "name": "this",
             "change": {"actions": ["no-op"], "after": {"template": [{"containers": [{"image": image}]}]}}}]})
    if words[0] == "apply":
        if scenario["interrupt"]:  # what Ctrl-C does: every process of the run gets the signal
            os.killpg(0, getattr(signal, scenario["interrupt"]))
            time.sleep(5)
        if scenario["apply_fails"]:
            broken()
        (box / "applied").write_text("yes")
        out("{}")
    if words[0] == "output":
        if words[-1] == "signing_public_key_pem":
            sys.stdout.write(scenario["public_key"])
            sys.exit(0)
        out({"certificate": [{"name": "_acme-challenge.design-test.orda-studio.dev.", "type": "CNAME",
                              "data": "token.authorize.certificatemanager.goog."}],
             "site": {"name": "design-test.orda-studio.dev", "type": "A", "data": "192.0.2.10"}})
    fail("unexpected terraform call")

line = " ".join(args)
grants = kept("grants.json", [])
if line.startswith("auth list"):
    out(scenario["account"])
if line.startswith("auth print-access-token"):
    out(scenario["token"])
if line.startswith("projects describe"):
    if scenario["no_project"]:
        fail()
    out("test-519219")
if line.startswith("org-policies describe"):
    if scenario["rule"] == "unreadable":
        fail("ERROR: PERMISSION_DENIED for " + scenario["email"])
    out({"spec": {"rules": [{"enforce": scenario["rule"] == "enforced"}]}})
if line.startswith("storage ls"):
    if "/settings/" in args[2]:
        if scenario["stored"] is None:
            fail("ERROR: (gcloud.storage.ls) One or more URLs matched no objects.")
        out()
    if "/licences/" in args[2]:
        if (box / "licence").exists():
            out(args[2])
        fail("ERROR: (gcloud.storage.ls) One or more URLs matched no objects.")
if line.startswith("storage cp"):
    source, target = [a for a in args[2:] if not a.startswith("--")]
    if target.startswith("gs://"):
        (box / "uploaded").write_text(Path(source).read_text())
    else:
        uploaded = box / "uploaded"
        Path(target).write_text(uploaded.read_text() if uploaded.exists() else scenario["stored"])
    sys.exit(0)
if "add-iam-policy-binding" in args:
    condition = option("--condition")
    grants.append({"role": option("--role"), "expression": condition[len("expression="):].split(",title=")[0]})
    keep("grants.json", grants)
    out()
if "remove-iam-policy-binding" in args:
    if scenario["remove_fails"]:
        fail()
    keep("grants.json", [g for g in grants if g["role"] != option("--role")])
    out()
if "get-iam-policy" in args:
    member = "user:" + scenario["email"]
    out({"bindings": [{"role": g["role"], "members": [member], "condition": {"expression": g["expression"]}}
                      for g in grants]})
if line.startswith("artifacts docker images describe"):
    out(scenario["digest"])
if line.startswith("run services update "):
    if scenario["deploy_fails"]:
        fail("ERROR: Revision failed to start for " + scenario["email"])
    keep("deployed.json", option("--image"))
    out()
if line.startswith("run services update-traffic"):
    if not scenario["stays_pinned"]:
        (box / "routed").write_text("latest")
    out()
if line.startswith("run services describe"):
    ready = "brain-00001" if scenario["not_ready"] else "brain-00002"
    pinned = scenario["pinned"] and not (box / "routed").exists()
    serving = ({"revisionName": "brain-00001", "percent": 100} if pinned
               else {"revisionName": ready, "percent": 100, "latestRevision": True})
    out({"spec": {"template": {"spec": {"containers": [{"image": kept("deployed.json", "placeholder")}]}}},
         "status": {"latestCreatedRevisionName": "brain-00002", "latestReadyRevisionName": ready,
                    "conditions": [{"type": "Ready", "status": "True"}], "traffic": [serving]}})
fail("unexpected gcloud call: " + line)
'''

DEFAULTS = {
    "account": EMAIL, "email": EMAIL, "token": TOKEN, "secret": SECRET, "key": KEY, "public_key": PUBLIC_KEY,
    "digest": DIGEST, "stored": STORED, "rule": "off", "no_project": False, "docker_down": False,
    "build_fails": False, "push_fails": False, "pip_fails": False, "plan_fails": False, "plan_refused": False,
    "apply_fails": False, "deploy_fails": False, "not_ready": False, "apply_would_revert": False,
    "admin_refused": False, "address_taken": False, "remove_fails": False, "missing": [], "no_answer": False,
    "terraform_version": "1.13.5", "sha": "0" * 64, "interrupt": "", "pinned": False, "stays_pinned": False,
    "context_host": "", "client": CLIENT, "plan_failures": 0, "after_plan_fails": False,
}
# Client id (hidden), then: go on, apply, put online.
ANSWERS = "\nyes\nyes\nyes\n"
PACKAGE = {
    "template-base/pyproject.toml": '[project]\nname = "x"\nversion = "0.9.1"\n',
    "template-base/server/Dockerfile": "FROM scratch\n",
    "template-base/server/requirements.txt": "nothing==1\n",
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
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        box = self.box = Path(folder.name)
        repo = self.repo = box / "repo"
        (repo / "scripts").mkdir(parents=True)
        (repo / "envs" / "test").mkdir(parents=True)
        for name in ("owner_service.sh", "plan_check.py", "tf_log.py"):
            shutil.copy(SCRIPTS / name, repo / "scripts" / name)
        self.home = box / "home-of-the-owner"
        self.home.mkdir()
        self.package(self.home / "template-base-v0.9.1.zip", PACKAGE)
        (box / "tmp").mkdir()
        (box / "bin").mkdir()

    def package(self, path, files, link=None):
        with zipfile.ZipFile(path, "w") as package:
            for name, text in files.items():
                package.writestr(name, text)
            if link:
                entry = zipfile.ZipInfo(link)
                entry.external_attr = 0o120777 << 16
                package.writestr(entry, "/etc/passwd")

    def run_script(self, answers=ANSWERS, arguments=(), terminal=None, **changes):
        box = self.box
        tools = box / "bin"
        source = f"#!{sys.executable}\n{STUB}"
        names = ["gcloud", "curl", "docker", "terraform", "terraform.stub", "python3", "pip.stub", "venv-python"]
        if changes.get("terraform_version", "1.13.5") != "1.13.5":
            names += ["sha256sum", "unzip"]
        for name in names:
            # The stand-in for pip is installed as "pip" inside the virtual environment.
            (tools / name).write_text(source.replace('if name == "pip":', 'if name in ("pip", "pip.stub"):'))
            (tools / name).chmod(0o755)
        (box / "scenario.json").write_text(json.dumps({**DEFAULTS, **changes}))
        for stale in ("calls.jsonl", "engines.json", "routed", "plans.json"):
            (box / stale).unlink(missing_ok=True)
        environment = {"PATH": f"{tools}:/usr/bin:/bin", "TB_BOX": str(box), "TB_WAIT_SECONDS": "0",
                       "TMPDIR": str(box / "tmp"), "HOME": str(self.home), "TF_LOG": "trace",
                       "TF_VAR_waf_preview": "false", "TF_CLI_ARGS_show": "-no-color",
                       "GOOGLE_APPLICATION_CREDENTIALS": "/somebody/else.key", **changes.pop("environment", {})}
        command = [os.environ.get("TB_TEST_BASH", "bash"), str(self.repo / "scripts" / "owner_service.sh"), *arguments]
        if terminal is None:
            done = subprocess.run(command, input=answers, env=environment, capture_output=True, text=True, timeout=60,
                                  start_new_session=True, cwd=self.home)
            self.code, self.output = done.returncode, done.stdout + done.stderr
        else:
            self.code, self.output = run_on_terminal(command, terminal, env=environment, cwd=self.home)
        log = box / "calls.jsonl"
        self.calls = [json.loads(x) for x in log.read_text().splitlines()] if log.exists() else []
        # Whatever happens: nothing secret or personal on screen, no token or key on a command line, and the private
        # folder is gone.
        for hidden in (TOKEN, EMAIL, ALERTS, SECRET, KEY, CLIENT, str(self.home)):
            self.assertNotIn(hidden, self.output)
        for hidden in (TOKEN, KEY):
            self.assertNotIn(hidden, json.dumps([c["args"] for c in self.calls]))
        self.assertEqual(list((box / "tmp").iterdir()), [], "the private folder was left behind")
        return self.output

    def lines(self, part, program="gcloud"):
        return [" ".join(c["args"]) for c in self.calls
                if c["program"] == program and part in " ".join(c["args"])]

    def terraform(self, verb):
        return [c for c in self.calls if c["program"].startswith("terraform") and verb in c["args"]]

    def left_granted(self):
        state = self.box / "grants.json"
        return json.loads(state.read_text()) if state.exists() else []

    def keys(self):
        return sorted(self.home.glob("design-test-licence-key*"))

    def uploads(self):
        """Copies that write to the bucket: the target, before --account, is a gs:// address."""
        return [x for x in self.lines("storage cp") if x.split()[-2].startswith("gs://")]

    def assert_no_change(self):
        for part in ("add-iam-policy-binding", "run services update"):
            self.assertEqual(self.lines(part), [], part)
        self.assertEqual(self.uploads(), [])
        self.assertFalse((self.box / "uploaded").exists())
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(self.lines(" push ", "docker"), [])
        self.assertEqual([c for c in self.calls if c["program"] == "venv-python"], [])

    # ------------------------------------------------------------------ the whole release

    def test_first_release(self):
        output = self.run_script()
        self.assertEqual(self.code, 0, output)
        self.assertNotIn("NOT YET", output)
        self.assertEqual(output.strip().splitlines()[-1], "Done. Copy everything above and paste it in the chat.")
        everything = [c["program"] + " " + " ".join(c["args"]) for c in self.calls]
        order = [next(i for i, x in enumerate(everything) if part in x) for part in (
            "projects describe", "docker info", "org-policies describe", "testIamPermissions",
            "gcloud storage ls gs://test-519219-tf-state/settings/", " build ", "-m venv",
            "/owner.auto.tfvars gs://test-519219-tf-state/settings/test/", " init ", " plan ", " show ",
            " apply ", " login ", " push ", "images describe", "run services update", "run services describe",
            "licences/owner-test.json", "new-licence", "output -json dns_records_to_add")]
        self.assertEqual(order, sorted(order))
        planned = next(a for a in self.terraform("plan")[0]["args"] if a.startswith("-out="))[5:]
        self.assertEqual(self.terraform("show")[0]["args"][-1], planned)
        self.assertEqual(self.terraform("apply")[0]["args"][-1], planned)
        init = self.terraform("init")[0]["args"]
        for argument in ("-backend-config=bucket=test-519219-tf-state", "-backend-config=prefix=platform",
                         "-lockfile=readonly"):
            self.assertIn(argument, init)
        env = self.terraform("plan")[0]["env"]
        self.assertEqual(env["GOOGLE_OAUTH_ACCESS_TOKEN"], TOKEN)
        self.assertEqual([k for k in env if k.startswith(("TF_LOG", "TF_VAR", "TF_CLI"))], [])
        for call in self.calls:
            if call["program"] == "gcloud" and call["args"][:2] != ["auth", "list"]:
                self.assertIn(f"--account={EMAIL}", call["args"])

    def test_terraform_counts_its_calls_against_the_project(self):
        self.run_script()
        calls = [c for c in self.calls if c["program"] == "terraform" and "version" not in c["args"]]
        self.assertEqual({a for c in calls for a in c["args"] if a in ("init", "plan", "show", "apply", "output")},
                         {"init", "plan", "show", "apply", "output"})
        for call in calls:
            self.assertEqual(call["env"].get("USER_PROJECT_OVERRIDE"), "true", call["args"])
            self.assertEqual(call["env"].get("GOOGLE_BILLING_PROJECT"), "test-519219", call["args"])

    def test_the_image_is_deployed_by_digest_under_a_new_tag(self):
        self.run_script()
        build = self.lines("build ", "docker")[0].split()
        image = build[build.index("-t") + 1]
        self.assertRegex(image, r"^me-west1-docker\.pkg\.dev/test-519219/tb-images/brain:v0\.9\.1-\d{14}-\d+$")
        self.assertTrue(self.lines("push", "docker")[0].endswith(image))
        self.assertTrue(build[build.index("-f") + 1].endswith("template-base/server/Dockerfile"))
        self.assertIn(f"--image=me-west1-docker.pkg.dev/test-519219/tb-images/brain@{DIGEST}",
                      self.lines("run services update brain")[0])
        self.assertIn("a later Terraform apply keeps this version", self.output)
        self.assertEqual(json.loads((self.box / "login.json").read_text()), TOKEN)
        self.run_script(answers="\nyes\nyes\n")
        again = self.lines("build ", "docker")[0].split()
        self.assertNotEqual(image, again[again.index("-t") + 1])

    def test_the_image_gets_files_the_service_can_read(self):
        self.run_script()
        self.assertEqual(json.loads((self.box / "modes.json").read_text()), ["0o644", "0o755"])

    def test_what_is_pasted_back(self):
        output = self.run_script()
        block = output.split("===== PASTE BACK: BEGIN =====")[1].split("===== PASTE BACK: END =====")[0]
        self.assertIn("CNAME  _acme-challenge.design-test.orda-studio.dev.  token.authorize", block)
        self.assertIn("A  design-test.orda-studio.dev  192.0.2.10", block)
        self.assertIn(PUBLIC_KEY, block)
        self.assertIn("https://design-test.orda-studio.dev/mcp", block)

    def test_the_licence_key_goes_to_a_private_file(self):
        output = self.run_script()
        [file] = self.keys()
        self.assertEqual(file.name, "design-test-licence-key.txt")
        self.assertEqual(file.stat().st_mode & 0o777, 0o600)
        self.assertEqual(file.read_text(), KEY + "\n")
        self.assertIn("~/design-test-licence-key.txt", output)
        call = next(c for c in self.calls if c["program"] == "venv-python")
        self.assertEqual(call["args"], ["-m", "tb_server.admin", "new-licence", "--bucket",
                                        "test-519219-brain-records", "--id", "owner-test", "--customer",
                                        "Owner (test)", "--address", EMAIL])
        self.assertEqual(call["env"]["GOOGLE_CLOUD_PROJECT"], "test-519219")
        self.assertNotIn("GOOGLE_APPLICATION_CREDENTIALS", call["env"])
        self.assertTrue(self.lines("-r ", "pip")[0].endswith("template-base/server/requirements.txt"))

    def test_running_again_makes_no_second_licence(self):
        self.run_script()
        output = self.run_script(answers="\nyes\nyes\n")
        self.assertEqual(self.code, 0, output)
        self.assertIn("ok nothing to change", output)
        self.assertIn("exists already; no second one is made", output)
        self.assertEqual(self.lines("new-licence", "venv-python"), [])
        self.assertEqual(len(self.lines("add-address", "venv-python")), 1)
        self.assertEqual([k.read_text() for k in self.keys()], [KEY + "\n"])
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(len(self.lines("run services update brain")), 1)
        # Nothing new to save the second time.
        self.assertEqual(self.uploads(), [])

    def test_a_lost_key_file_does_not_fail(self):
        self.run_script()
        self.keys()[0].unlink()
        output = self.run_script(answers="\nyes\nyes\n")
        self.assertEqual(self.code, 0, output)
        self.assertIn("not in this home folder", output)

    def test_an_old_key_file_is_not_overwritten(self):
        old = self.home / "design-test-licence-key.txt"
        old.write_text("an older key")
        self.run_script()
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual(old.read_text(), "an older key")
        self.assertEqual(len(self.keys()), 2)

    def test_the_key_file_is_found_again(self):
        (self.home / "design-test-licence-key.txt").write_text("an older note")
        self.run_script()
        [new] = [k for k in self.keys() if k.name != "design-test-licence-key.txt"]
        self.assertIn(f"Its key is in the file ~/{new.name}", self.run_script(answers="\nyes\nyes\n"))

    def test_address_filed_elsewhere(self):
        output = self.run_script(address_taken=True)
        self.assertEqual(self.code, 0, output)
        self.assertIn("already filed with another licence", output)
        self.assertEqual(self.keys()[0].read_text(), KEY + "\n")

    def test_licence_refused_for_now(self):
        output = self.run_script(admin_refused=True)
        self.assertEqual(self.code, 1)
        self.assertIn("NOT YET this sign-in may not write licence records yet", output)
        self.assertEqual(self.keys(), [])
        self.assertIn("PASTE BACK: END", output)

    def test_pinned_traffic_is_moved_to_the_new_version(self):
        output = self.run_script(pinned=True)
        self.assertEqual(self.code, 0, output)
        self.assertIn("serves every visitor", output)
        [line] = self.lines("run services update-traffic brain")
        for part in ("--to-latest", "--region=me-west1", "--project=test-519219"):
            self.assertIn(part, line)
        everything = [" ".join(c["args"]) for c in self.calls]
        self.assertLess(next(i for i, x in enumerate(everything) if x.startswith("run services update brain")),
                        everything.index(line))

    def test_a_version_that_serves_nobody_is_not_reported_online(self):
        output = self.run_script(pinned=True, stays_pinned=True)
        self.assertEqual(self.code, 1)
        self.assertIn("serving every visitor", output)
        self.assertNotIn("is ready, runs this image", output)

    def engines(self, verb):
        return [(host, context) for word, host, context in json.loads((self.box / "engines.json").read_text())
                if word == verb]

    def test_the_push_uses_the_same_engine_as_the_build(self):
        colima = "unix:///somewhere/colima.sock"
        self.run_script(context_host=colima)
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual(self.engines("build"), [("", "")])
        for verb in ("login", "push"):
            self.assertEqual(self.engines(verb), [(colima, "")], verb)
        # A named context wins over DOCKER_HOST, so it is the one to follow.
        self.run_script(answers="\nyes\nyes\n", context_host=colima,
                        environment={"DOCKER_CONTEXT": "colima", "DOCKER_HOST": "unix:///another.sock"})
        self.assertEqual(self.engines("push"), [(colima, "")])

    def test_a_docker_host_already_set_is_kept(self):
        self.run_script(context_host="unix:///not-this-one.sock", environment={"DOCKER_HOST": "unix:///mine.sock"})
        self.assertEqual(self.engines("push"), [("unix:///mine.sock", "")])
        self.assertEqual(self.engines("context"), [])

    # ------------------------------------------------------------------ settings

    def test_adding_the_account_is_said_before_the_yes(self):
        told = "Your account is also added, for good, to those who may write licence records"
        output = self.run_script(answers="\nno\n")
        self.assertLess(output.index(told), output.index("Type yes to go on"))
        output = self.run_script(answers=f"{CLIENT}\nyes\nyes\nyes\n")
        self.assertIn(told, output)
        self.assertNotIn(told, self.run_script(answers="yes\nyes\n"))

    def test_settings_keep_what_is_there_and_add_the_writer_and_the_client(self):
        self.run_script(answers=f"{CLIENT}\nyes\nyes\nyes\n")
        self.assertEqual(self.code, 0, self.output)
        expected = STORED + ('licence_record_writers = { owner = "user:%s" }\n' % EMAIL
                             + 'google_client_id = "%s"\n' % CLIENT)
        self.assertEqual((self.box / "uploaded").read_text(), expected)
        local = self.repo / "envs" / "test" / "owner.auto.tfvars"
        self.assertEqual(local.read_text(), expected)
        self.assertEqual(local.stat().st_mode & 0o777, 0o600)
        # Asked once only.
        output = self.run_script(answers="yes\nyes\n")
        self.assertEqual(self.code, 0, output)
        self.assertNotIn("Paste its client id", output)

    def test_no_client_id_is_allowed_and_asked_again(self):
        self.run_script()
        self.assertNotIn("google_client_id", (self.box / "uploaded").read_text())
        self.assertIn("Paste its client id", self.run_script(answers="\nyes\nyes\n"))

    def test_another_writer_is_kept(self):
        other = "user:other" + "@" + "example.com"
        stored = STORED + f'# who\nlicence_record_writers = {{ owner = "{other}" }}\ngoogle_client_id = ""\n'
        self.run_script(answers="yes\nyes\nyes\n", stored=stored)
        self.assertEqual(self.code, 0, self.output)
        self.assertIn(f'licence_record_writers = {{ owner = "{other}", owner2 = "user:{EMAIL}" }}',
                      (self.box / "uploaded").read_text())
        self.assertIn("# who\n", (self.box / "uploaded").read_text())

    def test_unknown_lines_stop_before_any_change(self):
        for extra in ('domain = "x.example.com"\n', "waf_preview = false\n", 'google_client_id = "a-client-secret-is-not-an-id"\n',
                      'licence_record_writers = { a = "allUsers" }\n', STORED):
            output = self.run_script(stored=STORED + extra)
            self.assertEqual(self.code, 1, extra)
            self.assertIn("not one of the four", output)
            self.assert_no_change()
            self.assertEqual(self.lines("build", "docker"), [])

    def test_missing_settings_file(self):
        output = self.run_script(stored=None)
        self.assertIn("two alert addresses", output)
        self.assertIn("may not read it", output)
        self.assertIn("not there yet", output)
        self.assert_no_change()

    def test_a_secret_pasted_as_client_id(self):
        output = self.run_script(answers="a-client-secret-is-not-an-id\n")
        self.assertEqual(self.code, 1)
        self.assertNotIn("a-client-secret-is-not-an-id", output)
        self.assert_no_change()

    # ------------------------------------------------------------------ checks stop before any change

    def test_checks_that_fail_change_nothing(self):
        for changes, words in (({"account": ""}, "gcloud auth login"), ({"no_project": True}, "cannot read project"),
                               ({"docker_down": True}, "docker does not answer"),
                               ({"rule": "enforced"}, "requireInvokerIam is enforced"),
                               ({"no_answer": True}, "could not check"),
                               ({"build_fails": True}, "did not build"), ({"pip_fails": True}, "licence tool"),
                               ({"pip_fails": "venv"}, "licence tool")):
            output = self.run_script(**changes)
            self.assertEqual(self.code, 1, changes)
            self.assertIn(words, output)
            self.assert_no_change()
            self.assertEqual(self.terraform("plan"), [], changes)

    def test_rule_is_read_through_the_security_project(self):
        self.run_script()
        line = self.lines("org-policies describe")[0]
        for part in ("run.managed.requireInvokerIam", "--project=test-519219", "--effective",
                     "--billing-project=security-519219"):
            self.assertIn(part, line)

    def test_rule_that_cannot_be_read_only_warns(self):
        output = self.run_script(rule="unreadable")
        self.assertEqual(self.code, 0, output)
        self.assertIn("Warning: could not read the organisation rule", output)

    def test_packages_that_are_refused(self):
        zip_file = self.home / "template-base-v0.9.1.zip"
        old = {**PACKAGE, "template-base/pyproject.toml": '[project]\nversion = "0.9.0"\n'}
        bare = {"template-base/pyproject.toml": PACKAGE["template-base/pyproject.toml"]}
        for files, link, words in ((old, None, "0.9.1 or newer is needed"), (bare, None, "not the service's package"),
                                   ({**PACKAGE, "../outside": "x"}, None, "leads outside"),
                                   ({**PACKAGE, "/tmp/outside": "x"}, None, "leads outside"),
                                   (PACKAGE, "template-base/link", "leads outside")):
            self.package(zip_file, files, link)
            output = self.run_script()
            self.assertEqual(self.code, 1, words)
            self.assertIn(words, output)
            self.assert_no_change()
        zip_file.write_text("not a zip")
        self.assertIn("could not unpack", self.run_script())
        self.assertFalse((self.box / "tmp" / "outside").exists())

    def test_newest_package_or_the_one_named(self):
        newer = self.home / "template-base-v0.10.0.zip"
        self.package(newer, {**PACKAGE, "template-base/pyproject.toml": '[project]\nversion = "0.10.0"\n'})
        os.utime(self.home / "template-base-v0.9.1.zip", (1, 1))
        self.assertIn("the package is version 0.10.0", self.run_script())
        self.assertIn("the package is version 0.9.1",
                      self.run_script(answers="\nyes\nyes\n", arguments=("template-base-v0.9.1.zip",)))
        newer.unlink()
        (self.home / "template-base-v0.9.1.zip").unlink()
        self.assertIn("there is no ~/template-base-v*.zip", self.run_script())

    def test_usage(self):
        for arguments in (("--nonsense",), ("a", "b")):
            self.run_script(arguments=arguments)
            self.assertEqual(self.code, 1)
            self.assertIn("usage:", self.output)
            self.assertEqual(self.calls, [])

    def test_other_settings_files_are_refused(self):
        for name in ("zz.auto.tfvars", "terraform.tfvars.json"):
            (self.repo / "envs" / "test" / name).write_text("waf_preview = false\n")
            self.assertIn("unexpected settings file", self.run_script())
            self.assert_no_change()
            (self.repo / "envs" / "test" / name).unlink()

    # ------------------------------------------------------------------ questions

    def test_only_yes_goes_on(self):
        for answers in ("\nno\n", "\ny\n", ""):
            self.run_script(answers=answers)
            self.assertEqual(self.code, 1)
            self.assert_no_change()
            self.assertEqual(self.terraform("plan"), [])

    def test_no_to_apply(self):
        self.run_script(answers="\nyes\nno\n")
        self.assertEqual(self.code, 1)
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(self.lines("push", "docker"), [])
        self.assertEqual(self.lines("run services update"), [])

    def test_no_to_going_online(self):
        self.run_script(answers="\nyes\nyes\nno\n")
        self.assertEqual(self.code, 1)
        self.assertEqual(self.lines("push", "docker"), [])
        self.assertEqual(self.lines("run services update"), [])

    # ------------------------------------------------------------------ temporary rights

    def test_an_owner_who_has_everything_gets_nothing_more(self):
        self.run_script()
        self.assertEqual(self.lines("add-iam-policy-binding"), [])
        self.assertEqual(self.lines("remove-iam-policy-binding"), [])

    def test_missing_rights_are_given_for_an_hour_and_taken_back(self):
        missing = ["compute.forwardingRules.create", "compute.regionSecurityPolicies.create",
                   "iam.serviceAccounts.actAs"]
        output = self.run_script(missing=missing)
        self.assertEqual(self.code, 0, output)
        added, removed = self.lines("add-iam-policy-binding"), self.lines("remove-iam-policy-binding")
        self.assertEqual([re.search(r"--role=(\S+)", x).group(1) for x in added],
                         [LOAD, ARMOR, "roles/iam.serviceAccountUser"])
        self.assertEqual([x.replace("add-iam", "remove-iam") for x in added], removed)
        for line in added:
            self.assertIn('--condition=expression=request.time < timestamp("', line)
            self.assertIn(",title=tb-owner-service", line)
        self.assertIn("iam service-accounts add-iam-policy-binding brain-run@test-519219", added[2])
        self.assertEqual(self.left_granted(), [])
        self.assertIn("ok the temporary rights are removed", output)

    def test_rights_are_taken_back_when_something_fails(self):
        for changes in ({"plan_fails": True}, {"plan_refused": True}, {"apply_fails": True}, {"push_fails": True},
                        {"deploy_fails": True}, {"not_ready": True}, {"interrupt": "SIGINT"},
                        {"interrupt": "SIGHUP"}):
            (self.box / "applied").unlink(missing_ok=True)
            self.run_script(missing=["compute.forwardingRules.create", "iam.serviceAccounts.actAs"], **changes)
            self.assertNotEqual(self.code, 0, changes)
            self.assertEqual(len(self.lines("remove-iam-policy-binding")), 2, changes)
            self.assertEqual(self.left_granted(), [], changes)
            self.assertEqual(self.keys(), [])

    def test_rights_that_cannot_be_removed(self):
        output = self.run_script(missing=["compute.forwardingRules.create"], remove_fails=True)
        self.assertIn("they end by themselves at", output)

    def test_not_the_owner(self):
        output = self.run_script(missing=["resourcemanager.projects.setIamPolicy", "run.services.update"])
        self.assertEqual(self.code, 1)
        self.assertIn("Sign in as its owner", output)
        self.assert_no_change()

    # ------------------------------------------------------------------ later steps

    def test_plan_refused(self):
        output = self.run_script(plan_refused=True)
        self.assertIn("public-access", output)
        self.assertEqual(self.terraform("apply"), [])
        self.assertEqual(self.lines("run services update"), [])

    def test_keys_typed_ahead_are_never_an_answer(self):
        # A stray key before the first question; then, with the client id, a yes and another stray key for the
        # questions that are not on the screen yet.
        output = self.run_script(terminal=[("", "]"), ("Paste its client id", "\nyes\n]"),
                                           ("Type yes to go on:", "yes\n"),
                                           ("Type yes to make exactly these changes:", "yes\n"),
                                           ("online:", "yes\n")])
        self.assertEqual(self.code, 0, output)
        self.assertEqual(len(self.terraform("apply")), 1)
        self.assertNotIn("that answer was not it", output)

    def test_only_the_word_yes_goes_on(self):
        for answer in ("]yes", "y", "no"):
            output = self.run_script(answers=f"\n{answer}\n")
            self.assertIn("Only the word yes goes on", output)
            self.assert_no_change()

    def assert_detail_shown(self, output):
        # run_script has already checked that the address, token, key, client id and home folder are not there.
        self.assertIn("The errors in full:", output)
        self.assertIn("write: broken pipe", output)
        for words in ("[address hidden]", "[token hidden]", "[key hidden]", "[client id hidden]", "file ~/x"):
            self.assertIn(words, output)
        self.assertNotIn("%40", output)
        self.assertNotIn("the-far-end", output, "the text is not bounded")

    def test_a_plan_that_fails_once_is_tried_again(self):
        output = self.run_script(plan_failures=1)
        self.assertEqual(self.code, 0, output)
        self.assertIn("trying again in 1 seconds (try 2 of 3)", output)
        self.assertNotIn("The errors in full:", output)
        self.assertEqual(len(self.terraform("plan")), 3)  # failed, worked, and the one after the deploy
        self.assertEqual(len(self.terraform("apply")), 1)

    def test_a_plan_that_keeps_failing_shows_why(self):
        output = self.run_script(plan_fails=True)
        self.assertEqual(self.code, 1)
        self.assertEqual(len(self.terraform("plan")), 3)
        self.assertEqual(self.terraform("apply"), [])
        self.assertIn("the plan failed", output)
        self.assert_detail_shown(output)

    def test_the_plan_after_the_deploy_is_tried_again_and_explained(self):
        output = self.run_script(after_plan_fails=True)
        self.assertEqual(self.code, 1)
        self.assertEqual(len(self.terraform("plan")), 4)
        self.assertEqual(len(self.terraform("apply")), 1)
        self.assertIn("NOT YET could not show that a later Terraform apply keeps this version", output)
        self.assert_detail_shown(output)

    def test_apply_fails(self):
        output = self.run_script(apply_fails=True)
        self.assertIn("error: Error when reading or editing KMSKeyRing", output)
        self.assert_detail_shown(output)
        self.assertIn("Run this script again", output)
        self.assertEqual(len(self.terraform("apply")), 1, "an apply is never repeated")
        self.assertEqual(self.lines("run services update"), [])

    def test_deploy_fails(self):
        output = self.run_script(deploy_fails=True)
        self.assertIn("The version before it keeps answering", output)
        self.assertEqual([c for c in self.calls if c["program"] == "venv-python"], [])

    def test_revision_not_ready(self):
        output = self.run_script(not_ready=True)
        self.assertEqual(self.code, 1)
        self.assertIn("does not report the new revision as ready", output)

    def test_an_apply_that_would_undo_the_version_is_told(self):
        output = self.run_script(apply_would_revert=True)
        self.assertEqual(self.code, 1)
        self.assertIn("NOT YET could not show that a later Terraform apply keeps this version", output)

    def test_download_with_wrong_checksum(self):
        output = self.run_script(terraform_version="1.5.0")
        self.assertIn("does not match its checksum", output)
        self.assert_no_change()

    @unittest.skipUnless(os.uname().sysname == "Linux" and os.uname().machine == "x86_64", "one platform is enough")
    def test_download_with_right_checksum(self):
        self.run_script(terraform_version="1.5.0",
                        sha="0dbe3fcc268eb670801af6a6456799d1ae26e72e73797f6c6167e18aafd1fd9a")
        self.assertEqual(self.code, 0, self.output)
        self.assertEqual(len([c for c in self.calls if c["program"] == "unzip"]), 1)


class Script(unittest.TestCase):
    def test_the_address_is_the_one_the_environment_builds(self):
        script = (SCRIPTS / "owner_service.sh").read_text()
        values = (SCRIPTS.parent / "envs" / "test" / "terraform.tfvars").read_text()
        domain = re.search(r"(?m)^DOMAIN=(\S+)", script).group(1)
        self.assertRegex(values, r'(?m)^domain\s*=\s*"%s"$' % re.escape(domain))


if __name__ == "__main__":
    unittest.main()
