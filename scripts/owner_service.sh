#!/usr/bin/env bash
# Puts the design service online in Test, and every later version of it, with the owner's own sign-in, normally in
# Google Cloud Shell. The service's package stays with the owner: only its built image leaves this machine, for the
# private registry. Safe to run again at any point.
#   bash scripts/owner_service.sh [path to the package zip]      (without one: the newest ~/template-base-v*.zip)
# It never prints an e-mail address, a token, a licence key or attribute values, because the owner pastes the output
# to us. One exception: when a plan or an apply fails, Terraform's error text is shown, with addresses, tokens, keys, the
# client id and the home folder hidden. It may quote other values, so it belongs in a private chat only.
# Must also work with macOS's old bash 3.2: no arrays, no ${x,,}, no mapfile.
set +x # a traced run would print the token
set -euo pipefail
umask 077

PROJECT=test-519219
SECURITY_PROJECT=security-519219 # pays for the question about the organisation's rules
REGION=me-west1
SERVICE=brain
RUNTIME="$SERVICE-run@$PROJECT.iam.gserviceaccount.com"
DOMAIN=design-test.orda-studio.dev # as in envs/test/terraform.tfvars
REGISTRY=$REGION-docker.pkg.dev
REPOSITORY=$REGISTRY/$PROJECT/tb-images/brain
STATE_BUCKET=$PROJECT-tf-state
STORED="gs://$STATE_BUCKET/settings/test/owner.auto.tfvars"
RECORDS=$PROJECT-brain-records
LICENCE=owner-test
OLDEST_PACKAGE=0.9.1
TF_WANTED=1.13.5
WAIT=${TB_WAIT_SECONDS:-300}
PAUSE=10
[ "$WAIT" -ge "$PAUSE" ] || PAUSE=1

WORK="" ACCOUNT="" MEMBER="" CONDITION="" CONDITION_EXPRESSION="" EXPIRES="" GRANTED="" SA_GRANTED=""
ZIP="" PKG="" VERSION="" FAILED=0 FINISHED=0

say() { printf '%s\n' "$*"; }
# Error text can quote who is signed in, and a home folder is often named after them.
hide() {
  sed -E -e 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/[address hidden]/g' \
    -e 's/[A-Za-z0-9._+-]+%40[A-Za-z0-9.-]+/[address hidden]/g' \
    -e 's/ya29\.[A-Za-z0-9._-]+/[token hidden]/g' -e 's/tbk_[A-Za-z0-9_-]+/[key hidden]/g' \
    -e 's/[0-9]+-[0-9a-z]+\.apps\.googleusercontent\.com/[client id hidden]/g' -e "s|${HOME:-/nonexistent}|~|g"
}
scrub() { tail -n 15 "$1" | hide; }
die() { say "STOPPED: $*"; say "Copy everything above and paste it in the chat."; exit 1; }
die_google() { [ ! -s "$WORK/gcloud.err" ] || scrub "$WORK/gcloud.err"; die "$@"; }
die_log() { local log=$1; shift; scrub "$log"; die "$@"; }
proven() { say "ok $*"; }
not_yet() { say "NOT YET $*"; FAILED=$((FAILED + 1)); }
py() { python3 -I -c "$@"; }
# Every Google call names the account, so a changed default cannot switch identity halfway.
g() { gcloud "$@" --account="$ACCOUNT" 2>"$WORK/gcloud.err"; }
# Keys typed ahead must never become part of an answer, or answer a question that nobody has read yet.
forget_typed() {
  [ ! -t 0 ] || python3 -I -c 'import sys, termios; termios.tcflush(sys.stdin, termios.TCIFLUSH)' 2>/dev/null || true
}
ask() { # only the whole word yes goes on; anything else, or no keyboard, is a no
  local answer=""
  forget_typed
  printf '%s ' "$1"
  read -r answer || answer=""
  say ""
  [ "$answer" != yes ] || return 0
  say "Only the word yes goes on, and that answer was not it."
  return 1
}
wait_until() { # repeat a check until it succeeds or DEADLINE has passed
  while true; do
    "$@" && return 0
    [ "$SECONDS" -lt "$DEADLINE" ] || return 1
    sleep "$PAUSE"
  done
}

has_binding() { # role; is this run's temporary grant in $WORK/policy.json?
  py 'import json,sys
role, member, expression = sys.argv[1:]
for b in json.load(sys.stdin).get("bindings", []):
    if (b.get("role") == role and member.lower() in [m.lower() for m in b.get("members", [])]
            and b.get("condition", {}).get("expression", "") == expression):
        sys.exit(0)
sys.exit(1)' "$1" "$MEMBER" "$CONDITION_EXPRESSION" <"$WORK/policy.json"
}
remove_grants() {
  [ -n "$GRANTED$SA_GRANTED" ] || return 0
  local role left=""
  for role in $GRANTED; do
    g projects remove-iam-policy-binding "$PROJECT" --member="$MEMBER" --role="$role" \
      --condition="$CONDITION" --format=none >/dev/null && continue
    # It may never have been added. Only a policy that can be read and lacks it proves that.
    if g projects get-iam-policy "$PROJECT" --format=json >"$WORK/policy.json" && ! has_binding "$role"; then
      continue
    fi
    left="$left $role"
  done
  if [ -n "$SA_GRANTED" ] && ! g iam service-accounts remove-iam-policy-binding "$RUNTIME" --project="$PROJECT" \
    --member="$MEMBER" --role=roles/iam.serviceAccountUser --condition="$CONDITION" --format=none >/dev/null; then
    if ! g iam service-accounts get-iam-policy "$RUNTIME" --project="$PROJECT" --format=json >"$WORK/policy.json" \
      || has_binding roles/iam.serviceAccountUser; then
      left="$left roles/iam.serviceAccountUser"
    fi
  fi
  GRANTED="" SA_GRANTED=""
  if [ -z "$left" ]; then
    say "ok the temporary rights are removed"
  else
    say "Could not remove:$left. Nothing to do: they end by themselves at $EXPIRES (UTC)."
  fi
}
cleanup() { # runs on success, on any error and on Ctrl-C
  local code=$?
  set +e
  [ ! -t 0 ] || stty echo 2>/dev/null # in case it stopped while a hidden answer was being typed
  trap '' INT TERM HUP PIPE # a second Ctrl-C or a closed window must not stop the tidying up
  [ "$FINISHED" = 1 ] || [ "$code" -lt 129 ] || say "Interrupted. Running this script again continues."
  remove_grants
  [ -z "$WORK" ] || rm -rf "$WORK"
  [ "$FINISHED" = 1 ] || [ "$code" != 0 ] || code=1 # bash 3.2 can lose the code of a failure
  exit "$code"
}

[ $# -le 1 ] || die "usage: bash scripts/owner_service.sh [path to the package zip]"
case "${1:-}" in
  -*) die "usage: bash scripts/owner_service.sh [path to the package zip]" ;;
esac
ZIP=${1:-}
case "$ZIP" in
  "" | /*) ;;
  *) ZIP="$PWD/$ZIP" ;;
esac
cd "$(dirname "$0")/.."
[ -d envs/test ] || die "envs/test is not in this copy of the repository; clone it again"
# Terraform reads such files by itself, and they could change what is built or who is told.
for file in envs/test/*.auto.tfvars envs/test/.*.auto.tfvars envs/test/*.tfvars.json envs/test/.*.tfvars.json; do
  [ -e "$file" ] || [ -L "$file" ] || continue
  [ "$file" = envs/test/owner.auto.tfvars ] || die "unexpected settings file $file; remove it, then run again"
done
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tb-service.XXXXXX")
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
export CLOUDSDK_CORE_DISABLE_PROMPTS=1
# Settings left in the shell must not change what Terraform does, make it log the token, or hand the licence tool
# somebody else's key file.
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_CLI_ARGS TF_CLI_ARGS_init TF_CLI_ARGS_plan TF_CLI_ARGS_apply \
  TF_WORKSPACE TF_DATA_DIR CLOUDSDK_CORE_LOG_HTTP GOOGLE_APPLICATION_CREDENTIALS
unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}"
export TF_IN_AUTOMATION=true TF_INPUT=0
# Some APIs refuse a person's token without a project to count the call against. Set here and not in envs/test,
# because the pipeline's identities may not be allowed to use the project that way.
export USER_PROJECT_OVERRIDE=true GOOGLE_BILLING_PROJECT="$PROJECT"

# 1. Checks. Nothing in the cloud is changed until all of them, and the build, have passed.
ACCOUNT=$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null || true)
[ -n "$ACCOUNT" ] || die "nobody is signed in. Run: gcloud auth login, then run this script again"
case "$ACCOUNT" in
  *.gserviceaccount.com) MEMBER="serviceAccount:$ACCOUNT" ;;
  *) MEMBER="user:$ACCOUNT" ;;
esac
g projects describe "$PROJECT" --format='value(projectId)' >"$WORK/project" \
  || die_google "cannot read project $PROJECT. Check that you are signed in as its owner"
[ "$(cat "$WORK/project")" = "$PROJECT" ] || die "cannot see project $PROJECT"
say "ok signed in, and $PROJECT is there"

command -v docker >/dev/null 2>&1 || die "docker is not installed; use Google Cloud Shell"
docker info >/dev/null 2>&1 || die "docker does not answer; use Google Cloud Shell, or start Docker"
say "ok docker works"

if [ -z "$ZIP" ]; then
  for file in "$HOME"/template-base-v*.zip; do
    [ -f "$file" ] || continue
    if [ -z "$ZIP" ] || [ "$file" -nt "$ZIP" ]; then ZIP=$file; fi
  done
  [ -n "$ZIP" ] || die "there is no ~/template-base-v*.zip. Upload the package, or give its path"
fi
[ -f "$ZIP" ] || die "there is no such package file"
code=0
# Readable by all, because the image keeps these modes and the service runs as its own user. The folder around
# them stays private.
(umask 022 && mkdir "$WORK/package" && py 'import stat, sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as package:
    entries = package.infolist()
    if len(entries) > 20000 or sum(e.file_size for e in entries) > 500 * 1024 * 1024:
        sys.exit(3)
    for entry in entries:
        name = entry.filename
        if (name.startswith("/") or "\\" in name or ".." in name.split("/") or ":" in name.split("/")[0]
                or stat.S_ISLNK(entry.external_attr >> 16)):
            sys.exit(2)
    package.extractall(sys.argv[2])' "$ZIP" "$WORK/package" 2>/dev/null) || code=$?
[ "$code" != 2 ] || die "the package holds a path that leads outside its own folder; it was not unpacked"
[ "$code" = 0 ] || die "could not unpack the package; upload the zip again"
# shellcheck disable=SC2016 # the dollar sign belongs to Python's pattern
py 'import pathlib, re, sys
top = pathlib.Path(sys.argv[1])
found = [d for d in [top] + sorted(top.iterdir())
         if (d / "server" / "Dockerfile").is_file() and (d / "pyproject.toml").is_file()]
if len(found) != 1:
    sys.exit(1)
project = re.search(r"(?ms)^\[project\]$(.*?)(?=^\[|\Z)", (found[0] / "pyproject.toml").read_text(encoding="utf-8"))
version = project and re.search(r"(?m)^version\s*=\s*\"(\d+\.\d+\.\d+)\"", project.group(1))
if not version or not (found[0] / "server" / "requirements.txt").is_file():
    sys.exit(1)
print(version.group(1))
print(found[0])' "$WORK/package" >"$WORK/found" 2>/dev/null \
  || die "the zip is not the service's package: it needs server/Dockerfile and pyproject.toml with a version"
{ read -r VERSION && read -r PKG; } <"$WORK/found"
py 'import sys
v = lambda text: tuple(int(x) for x in text.split("."))
sys.exit(0 if v(sys.argv[1]) >= v(sys.argv[2]) else 1)' "$VERSION" "$OLDEST_PACKAGE" \
  || die "the package is version $VERSION; $OLDEST_PACKAGE or newer is needed"
say "ok the package is version $VERSION"

# With this rule on, Google refuses a public service of this kind, and the apply would stop halfway.
if g org-policies describe run.managed.requireInvokerIam --project="$PROJECT" --effective \
  --billing-project="$SECURITY_PROJECT" --format=json >"$WORK/rule.json" \
  && py 'import json,sys
rules = json.load(sys.stdin).get("spec", {}).get("rules", [])
print("on" if any(str(r.get("enforce")).lower() == "true" for r in rules) else "off")' \
    <"$WORK/rule.json" >"$WORK/rule" 2>/dev/null; then
  [ "$(cat "$WORK/rule")" = off ] || die "the organisation rule run.managed.requireInvokerIam is enforced on \
$PROJECT, so visitors could not reach the service. Nothing was changed"
  say "ok no organisation rule stands in the way of a public address"
else
  say "Warning: could not read the organisation rule run.managed.requireInvokerIam. Going on; if it is enforced,"
  say "the apply stops with a refusal and nothing public is opened."
fi

# Asks Google which permissions this sign-in has. Prints the ones it lacks. 2: no answer.
lacking() { # URL of the resource, permission...
  local url=$1 token body
  shift
  token=$(g auth print-access-token) || return 2
  body=$(py 'import json,sys; print(json.dumps({"permissions": sys.argv[1:]}))' "$@")
  # The token goes in through curl's input, so that it is never on a command line.
  printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -fsS --config - -H 'Content-Type: application/json' \
    -d "$body" "$url:testIamPermissions" >"$WORK/permissions.json" 2>/dev/null || return 2
  py 'import json,sys
have = set(json.load(sys.stdin).get("permissions", []))
print(" ".join(p for p in sys.argv[1:] if p not in have))' "$@" <"$WORK/permissions.json" 2>/dev/null || return 2
}
PROJECT_URL="https://cloudresourcemanager.googleapis.com/v3/projects/$PROJECT"
RUNTIME_URL="https://iam.googleapis.com/v1/projects/$PROJECT/serviceAccounts/$RUNTIME"
# What this run does, by the narrowest role that allows it.
permissions_of() {
  case "$1" in
    roles/compute.loadBalancerAdmin)
      echo compute.addresses.create compute.forwardingRules.create compute.regionBackendServices.create \
        compute.regionUrlMaps.create compute.regionSslPolicies.create compute.regionTargetHttpProxies.create \
        compute.regionTargetHttpsProxies.create compute.regionNetworkEndpointGroups.create ;;
    roles/compute.securityAdmin) echo compute.regionSecurityPolicies.create compute.regionSecurityPolicies.update ;;
    roles/certificatemanager.editor)
      echo certificatemanager.certs.create certificatemanager.dnsauthorizations.create ;;
    roles/run.admin) echo run.services.update run.services.setIamPolicy ;;
    roles/storage.admin) echo storage.buckets.update storage.buckets.setIamPolicy storage.objects.create ;;
    roles/cloudkms.publicKeyViewer) echo cloudkms.cryptoKeyVersions.viewPublicKey ;;
    roles/artifactregistry.writer) echo artifactregistry.repositories.uploadArtifacts ;;
  esac
}
ROLES="roles/compute.loadBalancerAdmin roles/compute.securityAdmin roles/certificatemanager.editor roles/run.admin
  roles/storage.admin roles/cloudkms.publicKeyViewer roles/artifactregistry.writer"
EVERY=""
for role in $ROLES; do EVERY="$EVERY $(permissions_of "$role")"; done
cannot_check="could not check this sign-in's rights; run this script again in a few minutes"
# shellcheck disable=SC2086 # the lists are words on purpose
missing=$(lacking "$PROJECT_URL" resourcemanager.projects.setIamPolicy $EVERY) || die "$cannot_check"
needed=""
for role in $ROLES; do
  for permission in $(permissions_of "$role"); do
    case " $missing " in
      *" $permission "*) needed="$needed $role"; break ;;
    esac
  done
done
acts=$(lacking "$RUNTIME_URL" iam.serviceAccounts.actAs) \
  || die "could not check the rights on the service's own account. Was the platform applied to $PROJECT?"
if [ -n "$needed$acts" ]; then
  case " $missing " in
    *" resourcemanager.projects.setIamPolicy "*)
      die "this sign-in lacks rights on $PROJECT and may not give them. Sign in as its owner. Nothing was changed" ;;
  esac
fi
say "ok this sign-in has, or may give itself, the rights that are needed"

# 2. Settings: read now, saved after the build.
g storage ls "$STORED" >/dev/null \
  || die_google "cannot read $STORED, which holds the two alert addresses. Either this sign-in may not read it \
(sign in as the project's owner), or the file is not there yet (it is made when the platform is first set up)"
g storage cp --quiet "$STORED" "$WORK/stored.tfvars" >/dev/null \
  || die_google "could not read the settings; run this script again in a few minutes"
# source, target, client id to add ("" for none). Prints "writer" when it adds the account to those who write licence
# records, and "ask" when no client id is stored.
settings() {
  TB_MEMBER="$MEMBER" TB_CLIENT="$3" python3 -I -c 'import os,re,sys
source, target = sys.argv[1:]
member, client = os.environ["TB_MEMBER"], os.environ["TB_CLIENT"]
address = r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"
writer = r"[a-z][a-z0-9_-]*\s*=\s*\"(?:user|group|serviceAccount):" + address + r"\""
shapes = {
    "security_contact_email": r"\"" + address + r"\"",
    "notification_email": r"\"" + address + r"\"",
    "google_client_id": r"\"(?:[0-9]+-[0-9a-z]+\.apps\.googleusercontent\.com)?\"",
    "licence_record_writers": r"\{\s*(?:" + writer + r"(?:\s*,\s*" + writer + r")*)?\s*\}",
}
lines, seen = open(source, encoding="utf-8").read().split("\n"), {}
for number, line in enumerate(lines):
    if not line.strip() or line.lstrip().startswith(("#", "//")):
        continue
    match = re.fullmatch(r"\s*([a-z_]+)\s*=\s*(.*?)\s*", line)
    if not match or match.group(1) not in shapes or match.group(1) in seen \
            or not re.fullmatch(shapes[match.group(1)], match.group(2)):
        sys.exit(1)
    seen[match.group(1)] = number
if "security_contact_email" not in seen or "notification_email" not in seen:
    sys.exit(1)
while lines and not lines[-1].strip():
    lines.pop()
at = seen.get("licence_record_writers")
held = [] if at is None else re.findall(r"([a-z][a-z0-9_-]*)\s*=\s*\"([^\"]*)\"", lines[at].split("=", 1)[1])
if member.lower() not in [value.lower() for _, value in held]:
    names, name, count = [n for n, _ in held], "owner", 1
    while name in names:
        count += 1
        name = "owner%d" % count
    held.append((name, member))
    print("writer")
    new = "licence_record_writers = { %s }" % ", ".join("%s = \"%s\"" % pair for pair in held)
    if at is None:
        lines.append(new)
    else:
        lines[at] = new
if "google_client_id" not in seen:
    if client:
        lines.append("google_client_id = \"%s\"" % client)
    else:
        print("ask")
open(target, "w", encoding="utf-8").write("\n".join(lines) + "\n")' "$1" "$2"
}
refused="$STORED holds a line that is not one of the four this script knows, or lacks an alert address. Nothing from \
it was used"
answer=$(settings "$WORK/stored.tfvars" "$WORK/owner.auto.tfvars" "" 2>/dev/null) || die "$refused"
adding=""
case "$answer" in *writer*) adding=1 ;; esac
if [[ $answer == *ask* ]]; then
  say "The sign-in page can offer \"Continue with Google\" once there is a Google client (see the README)."
  forget_typed
  printf 'Paste its client id, or press Enter for licence keys only (what you paste is not shown): '
  client=""
  read -rs client || client=""
  say ""
  if [ -n "$client" ]; then
    [[ $client =~ ^[0-9]+-[0-9a-z]+\.apps\.googleusercontent\.com$ ]] \
      || die "that is not a client id (it ends in .apps.googleusercontent.com; never paste the client secret)"
    settings "$WORK/stored.tfvars" "$WORK/owner.auto.tfvars" "$client" >/dev/null || die "$refused"
  fi
fi
say "ok the settings are read"

# 3. Exactly the Terraform version the code was tested with.
TF=$(command -v terraform || true)
if [ -n "$TF" ]; then
  version=$("$TF" version 2>/dev/null || true)
  [ "${version%%$'\n'*}" = "Terraform v$TF_WANTED" ] || TF=""
fi
if [ -z "$TF" ]; then
  case "$(uname -s)_$(uname -m)" in
    Darwin_x86_64) platform=darwin_amd64 sum=92f76865230cbe6bb747e49cb3dc5b44a054324bbdd1a080bb127b326b94c404 ;;
    Darwin_arm64) platform=darwin_arm64 sum=1bf942231235e7e1a4c38c6d7b820e54f526ac487f87d19f0c4a425c6ddb62cb ;;
    Linux_x86_64) platform=linux_amd64 sum=0dbe3fcc268eb670801af6a6456799d1ae26e72e73797f6c6167e18aafd1fd9a ;;
    Linux_aarch64 | Linux_arm64)
      platform=linux_arm64 sum=fc1ddcb403fb57e25bdbdceb1ef2b1a102650c01b4d65dd3410082d2ef8b4417 ;;
    *) die "there is no Terraform download for this kind of computer; use Google Cloud Shell" ;;
  esac
  curl -fsSL -o "$WORK/terraform.zip" \
    "https://releases.hashicorp.com/terraform/$TF_WANTED/terraform_${TF_WANTED}_$platform.zip" \
    || die "could not download Terraform. Check the network and run this script again"
  if command -v sha256sum >/dev/null 2>&1; then got=$(sha256sum "$WORK/terraform.zip")
  else got=$(shasum -a 256 "$WORK/terraform.zip"); fi
  [ "${got%% *}" = "$sum" ] || die "the downloaded Terraform does not match its checksum, so it was not used"
  unzip -q "$WORK/terraform.zip" terraform -d "$WORK/bin" || die "could not unpack Terraform"
  TF="$WORK/bin/terraform"
fi
say "ok Terraform $TF_WANTED is ready"

# 4. Build the image, and what the licence tool needs, before anything is changed.
TAG="v$VERSION-$(date -u +%Y%m%d%H%M%S)-$RANDOM" # the registry never lets a tag be used twice
IMAGE="$REPOSITORY:$TAG"
say "Building the image (a few minutes; nothing is changed by this)..."
# One plain image for the machines Cloud Run has, without the extra build record some Docker versions attach.
BUILDX_NO_DEFAULT_ATTESTATIONS=1 docker build --platform linux/amd64 -f "$PKG/server/Dockerfile" -t "$IMAGE" "$PKG" \
  >"$WORK/build.log" 2>&1 || die_log "$WORK/build.log" "the image did not build. Nothing was changed"
say "ok the image is built"
if ! { python3 -m venv "$WORK/venv" && "$WORK/venv/bin/pip" install --quiet --disable-pip-version-check \
  -r "$PKG/server/requirements.txt"; } >"$WORK/pip.log" 2>&1; then
  die_log "$WORK/pip.log" "could not set up the licence tool. Nothing was changed"
fi
say "ok the licence tool is ready"

# 5. The first changes, after one question.
say "Next: save the settings in the state bucket and let Terraform compare what exists with the code."
[ -z "$adding" ] \
  || say "Your account is also added, for good, to those who may write licence records (licence_record_writers)."
[ -z "$needed$acts" ] \
  || say "Your own account also gets these rights for one hour:$needed${acts:+ roles/iam.serviceAccountUser}"
ask "Type yes to go on:" || die "you did not say yes, so nothing was changed"

EXPIRES=$(py 'import datetime as d
print((d.datetime.now(d.timezone.utc) + d.timedelta(minutes=60)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
CONDITION_EXPRESSION="request.time < timestamp(\"$EXPIRES\")"
CONDITION="expression=$CONDITION_EXPRESSION,title=tb-owner-service"
for role in $needed; do
  GRANTED="$GRANTED $role" # noted first, so that Ctrl-C during the call still removes it
  g projects add-iam-policy-binding "$PROJECT" --member="$MEMBER" --role="$role" \
    --condition="$CONDITION" --format=none >/dev/null || die_google "could not give $role"
  say "ok gave $role until $EXPIRES (UTC)"
done
if [ -n "$acts" ]; then
  SA_GRANTED=1
  g iam service-accounts add-iam-policy-binding "$RUNTIME" --project="$PROJECT" --member="$MEMBER" \
    --role=roles/iam.serviceAccountUser --condition="$CONDITION" --format=none >/dev/null \
    || die_google "could not give roles/iam.serviceAccountUser on the service's account"
  say "ok gave roles/iam.serviceAccountUser on the service's account until $EXPIRES (UTC)"
fi
rights_work() {
  local project account
  # shellcheck disable=SC2086
  project=$(lacking "$PROJECT_URL" $EVERY) || return 1
  account=$(lacking "$RUNTIME_URL" iam.serviceAccounts.actAs) || return 1
  [ -z "$project$account" ]
}
if [ -n "$needed$acts" ]; then
  say "Waiting for the rights to take effect (up to 5 minutes)..."
  DEADLINE=$((SECONDS + WAIT))
  # Not fatal: without a right Google refuses the change itself, and running again continues.
  if wait_until rights_work; then say "ok the rights work"; else say "They do not all show yet; trying anyway."; fi
fi

if ! cmp -s "$WORK/stored.tfvars" "$WORK/owner.auto.tfvars"; then
  g storage cp --quiet "$WORK/owner.auto.tfvars" "$STORED" >/dev/null \
    || die_google "could not save the settings; run this script again in a few minutes"
  say "ok the settings are saved"
fi
cp "$WORK/owner.auto.tfvars" envs/test/owner.auto.tfvars
chmod 600 envs/test/owner.auto.tfvars

# 6. Plan, then hold the plan against the hard rules.
fresh_token() {
  GOOGLE_OAUTH_ACCESS_TOKEN=$(g auth print-access-token) || die_google "could not get a sign-in token"
  export GOOGLE_OAUTH_ACCESS_TOKEN
}
tf() { "$TF" -chdir=envs/test "$@"; }
# What failed, for the owner's private chat: the short lines that are safe anywhere, then each error's own text. It is
# hidden first and cut after, so that a cut cannot leave half an address behind.
explain() { # Terraform's json log
  python3 scripts/tf_log.py "$1"
  say "The errors in full:"
  py 'import json,sys
found = []
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    try:
        event = json.loads(line)
        error = event["diagnostic"]
        if event["type"] != "diagnostic" or error["severity"] != "error":
            continue
        text = "%s: %s" % (error.get("summary", ""), error.get("detail", ""))
    except (ValueError, KeyError, TypeError, AttributeError):
        continue
    text = " ".join("".join(c if " " <= c <= "~" else " " for c in text).split())
    if text not in found:
        found.append(text)
for text in found[:5]:
    print("  " + text)
if len(found) > 5:
    print("  and %d more" % (len(found) - 5))
if not found:
    print("  Terraform gave no error text")' "$1" | hide | cut -c1-600 || true
}
# A plan changes nothing, and one that failed on a passing fault works a moment later. An apply is never repeated.
plan() { # file to save it in; the exit code is Terraform's: 0 nothing to change, 2 changes
  local try=1 code
  while true; do
    code=0
    tf plan -input=false -lock-timeout=5m -detailed-exitcode -json -out="$1" >"$1.jsonl" 2>&1 || code=$?
    case "$code" in 0 | 2) return "$code" ;; esac
    [ "$try" -lt 3 ] || break
    try=$((try + 1))
    python3 scripts/tf_log.py "$1.jsonl"
    say "The plan did not finish; trying again in $PAUSE seconds (try $try of 3)..."
    sleep "$PAUSE"
    fresh_token
  done
  explain "$1.jsonl"
  return "$code"
}
fresh_token
tf init -input=false -lockfile=readonly -backend-config="bucket=$STATE_BUCKET" -backend-config="prefix=platform" \
  >"$WORK/init.log" 2>&1 \
  || die_log "$WORK/init.log" "Terraform could not start; run this script again in a few minutes"
say "Planning (nothing is changed by this)..."
code=0
plan "$WORK/tfplan" || code=$?
if [ "$code" != 0 ] && [ "$code" != 2 ]; then
  die "the plan failed; nothing was changed by Terraform. Run this script again in a few minutes"
fi
tf show -json "$WORK/tfplan" >"$WORK/plan.json" 2>/dev/null || die "could not read the plan"
python3 scripts/plan_check.py "$WORK/plan.json" --summary || die "the plan breaks a hard rule, so it was not applied"
say "ok the plan passes the hard rules"

# 7. Apply exactly the plan that was checked.
if [ "$code" = 2 ]; then
  say "Expect a few alert e-mails (access rights and bucket access changed). That is this script."
  ask "Type yes to make exactly these changes:" || die "you did not say yes, so the plan was not applied"
  fresh_token
  say "Applying (this can take several minutes)..."
  if ! tf apply -input=false -lock-timeout=5m -json "$WORK/tfplan" >"$WORK/apply.jsonl" 2>&1; then
    explain "$WORK/apply.jsonl"
    die "the apply did not finish. Run this script again: it continues where it stopped"
  fi
  say "ok applied"
else
  say "ok nothing to change"
fi

# 8. Put this version online, by its digest.
ask "Type yes to put version $VERSION online:" || die "you did not say yes, so the version online was not changed"
token=$(g auth print-access-token) || die_google "could not get a sign-in token"
# The private settings folder below would also drop the chosen Docker context (Colima and the like), so the engine
# that built the image is named first. DOCKER_CONTEXT, where set, wins over DOCKER_HOST.
if [ -n "${DOCKER_CONTEXT:-}" ] || [ -z "${DOCKER_HOST:-}" ]; then
  engine=$(docker context inspect --format '{{.Endpoints.docker.Host}}' 2>/dev/null) || engine=""
  if [ -n "$engine" ]; then
    export DOCKER_HOST="$engine"
    unset DOCKER_CONTEXT
  fi
fi
# The sign-in to the registry is kept in the private folder, which is removed at the end.
printf '%s' "$token" | docker --config "$WORK/docker" login -u oauth2accesstoken --password-stdin \
  "https://$REGISTRY" >"$WORK/login.log" 2>&1 || die_log "$WORK/login.log" "could not sign in to the image registry"
docker --config "$WORK/docker" push "$IMAGE" >"$WORK/push.log" 2>&1 \
  || die_log "$WORK/push.log" "could not push the image; run this script again in a few minutes"
DIGEST=$(g artifacts docker images describe "$IMAGE" --project="$PROJECT" --format='value(image_summary.digest)') \
  || die_google "could not read the pushed image's digest"
[[ $DIGEST =~ ^sha256:[0-9a-f]{64}$ ]] || die "the registry gave no digest for the pushed image"
say "ok the image is in the registry: $TAG"
say "Starting the new version..."
g run services update "$SERVICE" --image="$REPOSITORY@$DIGEST" --region="$REGION" --project="$PROJECT" \
  --format=none >/dev/null \
  || die_google "the new version did not start. The version before it keeps answering. The reason is in the \
service's log in the console (Cloud Run, $SERVICE, Logs)"
# Traffic pinned to an older revision, as a roll-back in the console leaves it, stays there through the update.
g run services update-traffic "$SERVICE" --to-latest --region="$REGION" --project="$PROJECT" --format=none >/dev/null \
  || die_google "the new version is there but visitors could not be sent to it. Run this script again"
ready() {
  g run services describe "$SERVICE" --region="$REGION" --project="$PROJECT" --format=json >"$WORK/service.json" \
    || return 1
  py 'import json,sys
s = json.load(sys.stdin)
status = s.get("status", {})
containers = s.get("spec", {}).get("template", {}).get("spec", {}).get("containers", [{}])
serving = sum(t.get("percent", 0) for t in status.get("traffic", [])
              if t.get("revisionName") == status.get("latestReadyRevisionName"))
good = (containers[0].get("image") == sys.argv[1]
        and serving == 100
        and status.get("latestReadyRevisionName")
        and status.get("latestReadyRevisionName") == status.get("latestCreatedRevisionName")
        and any(c.get("type") == "Ready" and c.get("status") == "True" for c in status.get("conditions", [])))
if good:
    print(status["latestReadyRevisionName"])
sys.exit(0 if good else 1)' "$REPOSITORY@$DIGEST" <"$WORK/service.json" >"$WORK/revision" 2>/dev/null
}
DEADLINE=$((SECONDS + WAIT))
wait_until ready || die "Cloud Run does not report the new revision as ready and serving every visitor. Look at \
the service in the console (Revisions, and Logs)"
proven "revision $(cat "$WORK/revision") is ready, runs this image and serves every visitor"

# Terraform owns the shape of the service, not the version in it. Plan once more to see that this holds.
fresh_token
code=0
plan "$WORK/after" || code=$?
if { [ "$code" = 0 ] || [ "$code" = 2 ]; } && tf show -json "$WORK/after" >"$WORK/after.json" 2>/dev/null \
  && py 'import json,sys
found = [r["change"]["after"]["template"][0]["containers"][0]["image"]
         for r in json.load(sys.stdin).get("resource_changes", [])
         if r.get("type") == "google_cloud_run_v2_service"]
sys.exit(0 if found == [sys.argv[1]] else 1)' "$REPOSITORY@$DIGEST" <"$WORK/after.json" 2>/dev/null; then
  proven "a later Terraform apply keeps this version"
  if [ "$code" = 2 ]; then
    say "Note: Terraform would still change other things:"
    python3 scripts/plan_check.py "$WORK/after.json" --summary || true
  fi
else
  not_yet "could not show that a later Terraform apply keeps this version"
fi

# 9. One paid licence under the owner's address, made once.
KEY_FILE="$HOME/design-test-licence-key.txt"
admin() { # the package's own command, with this sign-in's application default credentials
  (cd "$WORK/venv" && PYTHONPATH="$PKG:$PKG/server" PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    GOOGLE_CLOUD_PROJECT="$PROJECT" "$WORK/venv/bin/python" -m tb_server.admin "$@")
}
look_for_licence() { # sets LICENSED to yes or no; fails while the bucket cannot be read
  if g storage ls "gs://$RECORDS/licences/$LICENCE.json" >/dev/null; then LICENSED=yes; return 0; fi
  # Only "there is no such file" may lead to a new one.
  grep -q 'matched no objects' "$WORK/gcloud.err" || return 1
  LICENSED=no
}
make_licence() { # fails only when it is worth trying again
  local file=$KEY_FILE key
  [ ! -e "$file" ] && [ ! -L "$file" ] || file="$HOME/design-test-licence-key-$(date -u +%Y%m%d%H%M%S).txt"
  # The tool prints the key, so everything it prints goes straight into a file only the owner can read.
  (set -C; : >"$file") 2>/dev/null || { not_yet "could not write the key file in your home folder"; return 0; }
  chmod 600 "$file"
  admin new-licence --bucket "$RECORDS" --id "$LICENCE" --customer "Owner (test)" --address "$ACCOUNT" \
    >"$file" 2>"$WORK/admin.err" || true
  key=$(grep -m 1 -E '^tbk_[A-Za-z0-9_-]+$' "$file" || true)
  if [ -n "$key" ]; then
    printf '%s\n' "$key" >"$file"
    proven "a paid licence is made. Its key is in the file ~/${file##*/} (only you can read it; do not paste it)"
    if grep -q 'filed with licence' "$WORK/admin.err"; then
      say "Note: your address is already filed with another licence, so Google sign-in opens that one."
    elif [ -s "$WORK/admin.err" ]; then
      not_yet "the licence is made but your address is not filed with it; run this script again"
    fi
    return 0
  fi
  rm -f "$file"
  grep -Eqi '403|forbidden|permission|does not have' "$WORK/admin.err" && return 1
  scrub "$WORK/admin.err"
  not_yet "the licence was not made. If the lines above speak of credentials, run: \
gcloud auth application-default login, then this script again"
}
LICENSED=""
DEADLINE=$((SECONDS + WAIT)) # a new right on the records bucket takes a few minutes
if ! wait_until look_for_licence; then
  scrub "$WORK/gcloud.err"
  not_yet "could not look for the licence; run this script again in 10 minutes"
elif [ "$LICENSED" = yes ]; then
  proven "the licence $LICENCE exists already; no second one is made"
  found=""
  for file in "$HOME"/design-test-licence-key*.txt; do
    grep -qs '^tbk_' "$file" || continue
    if [ -z "$found" ] || [ "$file" -nt "$found" ]; then found=$file; fi
  done
  if [ -n "$found" ]; then say "Its key is in the file ~/${found##*/}"
  else say "Its key file is not in this home folder. If you need the key, tell us in the chat."; fi
  # Repairs a run that stopped between making the licence and filing the address.
  if ! admin add-address --bucket "$RECORDS" --id "$LICENCE" --address "$ACCOUNT" >"$WORK/admin.log" 2>&1; then
    if grep -q 'filed with licence' "$WORK/admin.log"; then
      say "Note: your address is filed with another licence, and was left there."
    else
      scrub "$WORK/admin.log"
      not_yet "could not file your address with the licence; run this script again in 10 minutes"
    fi
  fi
elif ! wait_until make_licence; then
  scrub "$WORK/admin.err"
  not_yet "this sign-in may not write licence records yet; run this script again in 10 minutes. If it still says \
so, run: gcloud auth application-default login"
fi

# 10. What goes back to us. Nothing here is secret.
fresh_token
tf output -json dns_records_to_add >"$WORK/dns.json" 2>/dev/null || die "could not read the DNS records"
tf output -raw signing_public_key_pem >"$WORK/public.pem" 2>/dev/null || die "could not read the public key"
grep -q 'BEGIN PUBLIC KEY' "$WORK/public.pem" || die "the public key output does not hold a public key"
py 'import json,sys
records = json.load(sys.stdin)
certificate = records["certificate"]
for r in (certificate if isinstance(certificate, list) else [certificate]) + [records["site"]]:
    print("  %s  %s  %s" % (r["type"], r["name"], r["data"]))' <"$WORK/dns.json" >"$WORK/dns.txt" 2>/dev/null \
  || die "could not read the DNS records"
remove_grants
say ""
say "===== PASTE BACK: BEGIN ====="
say "DNS records to add (type, name, value):"
cat "$WORK/dns.txt"
say "Signing public key:"
cat "$WORK/public.pem"
say ""
say "Address: https://$DOMAIN/mcp"
say "===== PASTE BACK: END ====="
FINISHED=1
[ "$FAILED" = 0 ] || say "Some steps are NOT YET: run this script again in 10 minutes."
say "Done. Copy everything above and paste it in the chat."
[ "$FAILED" = 0 ]
