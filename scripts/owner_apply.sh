#!/usr/bin/env bash
# Builds and checks envs/security with the owner's own sign-in, normally in Google Cloud Shell. The GitHub
# pipeline must not be able to touch the Security project, so a person runs this. Safe to run again at any point.
#   bash scripts/owner_apply.sh [--account NAME] [--allow-destroy ADDRESS]...
# --allow-destroy names one thing the plan may delete or replace, when that is meant (see scripts/plan_check.py).
# It never prints an e-mail address, a token or attribute values, because the owner pastes the output to us.
# Must also work with macOS's old bash 3.2: no arrays, no ${x,,}, no mapfile.
set +x # a traced run would print the token
set -euo pipefail
umask 077

PROJECT=security-519219
TEST_PROJECT=test-519219
TF_WANTED=1.13.5
WAIT=${TB_WAIT_SECONDS:-300}
PAUSE=10
[ "$WAIT" -ge "$PAUSE" ] || PAUSE=1

WORK="" ACCOUNT="" ORG="" MEMBER="" CONDITION="" EXPIRES="" GRANTED="" LEFTOVER="" ALLOW="" FAILED=0 FINISHED=0

say() { printf '%s\n' "$*"; }
# Error text from Google can quote who is signed in.
scrub() { tail -n 15 "$1" | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/[address hidden]/g; s/ya29\.[A-Za-z0-9._-]+/[token hidden]/g'; }
die() { say "STOPPED: $*"; say "Copy everything above and paste it in the chat."; exit 1; }
die_google() { [ ! -s "$WORK/gcloud.err" ] || scrub "$WORK/gcloud.err"; die "$@"; }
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
  # A plain "no" is an answer one of the questions offers, so it needs no explaining.
  [ "$answer" = no ] || say "Only the word yes goes on, and that answer was not it."
  return 1
}
wait_until() { # repeat a check until it succeeds or DEADLINE has passed
  while true; do
    "$@" && return 0
    [ "$SECONDS" -lt "$DEADLINE" ] || return 1
    sleep "$PAUSE"
  done
}

has_binding() { # role, condition expression ("" means held without a condition); reads $WORK/policy.json
  py 'import json,sys
role, member, expression = sys.argv[1:]
for b in json.load(sys.stdin).get("bindings", []):
    if (b.get("role") == role and member.lower() in [m.lower() for m in b.get("members", [])]
            and b.get("condition", {}).get("expression", "") == expression):
        sys.exit(0)
sys.exit(1)' "$1" "$MEMBER" "$2" <"$WORK/policy.json"
}
remove_grants() {
  [ -n "$GRANTED" ] || return 0
  local role left=""
  for role in $GRANTED; do
    g organizations remove-iam-policy-binding "$ORG" --member="$MEMBER" --role="$role" \
      --condition="$CONDITION" --format=none >/dev/null && continue
    # It may never have been added. Only a policy that can be read and lacks it proves that.
    if g organizations get-iam-policy "$ORG" --format=json >"$WORK/policy.json" \
      && ! has_binding "$role" "${CONDITION_EXPRESSION}"; then continue; fi
    left="$left $role"
  done
  GRANTED=""
  if [ -z "$left" ]; then
    say "ok the temporary rights are removed"
  else
    say "Could not remove:$left. Nothing to do: they end by themselves at $EXPIRES (UTC)."
  fi
}
delete_leftover() { # the bucket that should have been refused; it is empty
  [ -n "$LEFTOVER" ] || return 0
  if g storage buckets delete "gs://$LEFTOVER" >/dev/null; then
    say "ok deleted the empty trial bucket $LEFTOVER"
  else
    say "NOT YET could not delete the empty bucket $LEFTOVER; please paste this line in the chat"
  fi
  LEFTOVER=""
}
cleanup() { # runs on success, on any error and on Ctrl-C
  local code=$?
  set +e
  [ ! -t 0 ] || stty echo 2>/dev/null # in case it stopped while a hidden answer was being typed
  trap '' INT TERM HUP PIPE # a second Ctrl-C or a closed window must not stop the tidying up
  [ "$FINISHED" = 1 ] || [ "$code" -lt 129 ] || say "Interrupted. Running this script again continues."
  delete_leftover
  remove_grants
  [ -z "$WORK" ] || rm -rf "$WORK"
  [ "$FINISHED" = 1 ] || [ "$code" != 0 ] || code=1 # bash 3.2 can lose the code of a failure
  exit "$code"
}

while [ $# -gt 0 ]; do
  case "$1" in
    --account) [ $# -ge 2 ] || die "--account needs a name after it"; ACCOUNT=$2; shift 2 ;;
    --allow-destroy)
      [ $# -ge 2 ] && [ -n "$2" ] || die "--allow-destroy needs the address of one thing after it"
      ALLOW="$ALLOW$2"$'\n'; shift 2 ;;
    *) die "unknown option. Usage: bash scripts/owner_apply.sh [--account NAME] [--allow-destroy ADDRESS]..." ;;
  esac
done
cd "$(dirname "$0")/.."
[ -d envs/security ] || die "envs/security is not in this copy of the repository; clone it again"
# Terraform reads such files by itself, and they could change what is built or who is told.
for file in envs/security/*.auto.tfvars envs/security/.*.auto.tfvars envs/security/*.tfvars.json \
  envs/security/.*.tfvars.json; do
  [ -e "$file" ] || [ -L "$file" ] || continue
  [ "$file" = envs/security/owner.auto.tfvars ] || die "unexpected settings file $file; remove it, then run again"
done
WORK=$(mktemp -d "${TMPDIR:-/tmp}/tb-owner.XXXXXX")
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
export CLOUDSDK_CORE_DISABLE_PROMPTS=1
# Settings left in the shell must not change what Terraform does, or make it log the token.
unset TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_CLI_ARGS TF_CLI_ARGS_init TF_CLI_ARGS_plan TF_CLI_ARGS_apply \
  TF_WORKSPACE TF_DATA_DIR CLOUDSDK_CORE_LOG_HTTP
unset "${!TF_VAR_@}" "${!TF_CLI_ARGS@}"
export TF_IN_AUTOMATION=true TF_INPUT=0

# 1. Who is signing in, and where the project sits.
[ -n "$ACCOUNT" ] || ACCOUNT=$(gcloud auth list --filter=status:ACTIVE --format='value(account)' 2>/dev/null || true)
[ -n "$ACCOUNT" ] || die "nobody is signed in. Run: gcloud auth login, then run this script again"
case "$ACCOUNT" in
  *.gserviceaccount.com) MEMBER="serviceAccount:$ACCOUNT" ;;
  *) MEMBER="user:$ACCOUNT" ;;
esac
g projects describe "$PROJECT" --format=json >"$WORK/project.json" \
  || die_google "cannot read project $PROJECT. Check that you are signed in as its owner"
read -r NUMBER PARENT_TYPE FOLDER <<<"$(py 'import json,sys
p = json.load(sys.stdin); up = p.get("parent", {})
print(p.get("projectNumber", "-"), up.get("type", "-"), up.get("id", "-"))' <"$WORK/project.json")"
[ "$PARENT_TYPE" = folder ] || die "$PROJECT is not inside a folder. Move the three projects into one folder first"
FOLDER_PARENT=$(g resource-manager folders describe "$FOLDER" --format='value(parent)') \
  || die_google "cannot read the folder that holds $PROJECT"
case "$FOLDER_PARENT" in
  organizations/*) ORG=${FOLDER_PARENT#organizations/} ;;
  *) die "the folder does not sit directly under the organisation" ;;
esac
say "ok signed in; $PROJECT is in a folder directly under the organisation"

# Asks Google which permissions this sign-in has on an organisation or folder. 0: all, 1: not all, 2: no answer.
allowed() { # resource, permission...
  local resource=$1 token body
  shift
  token=$(g auth print-access-token) || return 2
  body=$(py 'import json,sys; print(json.dumps({"permissions": sys.argv[1:]}))' "$@")
  # The token goes in through curl's input, so that it is never on a command line.
  printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -fsS --config - -H 'Content-Type: application/json' \
    -d "$body" "https://cloudresourcemanager.googleapis.com/v3/$resource:testIamPermissions" \
    >"$WORK/permissions.json" 2>/dev/null || return 2
  py 'import json,sys
sys.exit(0 if set(sys.argv[1:]) <= set(json.load(sys.stdin).get("permissions", [])) else 1)' "$@" \
    <"$WORK/permissions.json" 2>/dev/null
}
# Without these the temporary rights cannot be given, or Terraform stops halfway at the folder's access log.
for need in "organizations/$ORG resourcemanager.organizations.setIamPolicy" \
  "folders/$FOLDER resourcemanager.folders.setIamPolicy"; do
  code=0
  allowed "${need% *}" "${need#* }" || code=$?
  [ "$code" != 1 ] || die "this sign-in must be Organization Administrator of your organisation. Nothing was changed"
  [ "$code" = 0 ] || die "could not check this sign-in's rights; run this script again in a few minutes"
done
say "ok this sign-in has the Organization Administrator rights that are needed"

# 2. Exactly the Terraform version the code was tested with.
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

# 3. Nothing can be built in a project that nobody pays for.
billing() { # prints "yes|no account" for a project
  g billing projects describe "$1" --format=json >"$WORK/billing.json" || return 1
  py 'import json,sys
b = json.load(sys.stdin)
print("yes" if b.get("billingEnabled") else "no", b.get("billingAccountName", "").split("/")[-1])' <"$WORK/billing.json"
}
state=$(billing "$PROJECT") || die_google "cannot read how $PROJECT is paid for"
if [ "${state%% *}" != yes ]; then
  state=$(billing "$TEST_PROJECT") || die_google "cannot read how $TEST_PROJECT is paid for"
  [ "${state%% *}" = yes ] || die "$TEST_PROJECT has no billing account either; set up billing in the console"
  say "Security will be paid from the same billing account as Test."
  ask "Type yes to link it:" || die "nothing was changed"
  g billing projects link "$PROJECT" --billing-account="${state#* }" >/dev/null \
    || die_google "could not link billing. A billing administrator has to do this"
fi
say "ok $PROJECT has billing"

# 4. The first changes, after one question.
say "Next: switch on a few Google services in $PROJECT, make the bucket for Terraform's state,"
say "and give your own account two rights (organisation rules, log routing) for one hour."
ask "Type yes to go on:" || die "you did not say yes, so nothing further was changed"
g services enable cloudresourcemanager.googleapis.com serviceusage.googleapis.com orgpolicy.googleapis.com \
  iam.googleapis.com logging.googleapis.com storage.googleapis.com cloudkms.googleapis.com \
  monitoring.googleapis.com essentialcontacts.googleapis.com --project="$PROJECT" >/dev/null \
  || die_google "could not switch on the Google services; run this script again in a few minutes"
export CLOUDSDK_CORE_PROJECT="$PROJECT" # whatever project the shell had selected does not matter
say "ok the Google services are on"

BUCKET="$PROJECT-tf-state"
if g storage buckets describe "gs://$BUCKET" --raw --format=json >"$WORK/bucket.json"; then
  owner=$(py 'import json,sys; print(json.load(sys.stdin).get("projectNumber", ""))' <"$WORK/bucket.json")
  [ "$owner" = "$NUMBER" ] || die "a bucket named $BUCKET exists but is not in $PROJECT; nothing was written to it"
else
  g storage buckets create "gs://$BUCKET" --project="$PROJECT" --location=me-west1 \
    --uniform-bucket-level-access --public-access-prevention >/dev/null \
    || die_google "could not make the bucket $BUCKET"
fi
# Also repairs a bucket left half set up by an earlier run.
g storage buckets update "gs://$BUCKET" --uniform-bucket-level-access --public-access-prevention --versioning \
  >/dev/null || die_google "could not protect the bucket $BUCKET"
say "ok the state bucket $BUCKET is private and keeps old versions"

EXPIRES=$(py 'import datetime as d
print((d.datetime.now(d.timezone.utc) + d.timedelta(minutes=60)).strftime("%Y-%m-%dT%H:%M:%SZ"))')
CONDITION_EXPRESSION="request.time < timestamp(\"$EXPIRES\")"
CONDITION="expression=$CONDITION_EXPRESSION,title=tb-owner-apply"
g organizations get-iam-policy "$ORG" --format=json >"$WORK/policy.json" \
  || die_google "cannot read the organisation's access list; you need to be Organisation Administrator"
for role in roles/orgpolicy.policyAdmin roles/logging.configWriter; do
  if has_binding "$role" ""; then say "ok you already hold $role"; continue; fi
  GRANTED="$GRANTED $role" # noted first, so that Ctrl-C during the call still removes it
  g organizations add-iam-policy-binding "$ORG" --member="$MEMBER" --role="$role" \
    --condition="$CONDITION" --format=none >/dev/null \
    || die_google "could not give $role; you need to be Organisation Administrator"
  say "ok gave $role until $EXPIRES (UTC)"
done

rights_work() { allowed "organizations/$ORG" orgpolicy.policies.create logging.sinks.create; }
if [ -n "$GRANTED" ]; then
  say "Waiting for the two rights to take effect (up to 5 minutes)..."
  DEADLINE=$((SECONDS + WAIT))
  # Not fatal: without the rights Google refuses the change itself, and running again continues.
  if wait_until rights_work; then say "ok the two rights work"; else say "They do not show yet; trying anyway."; fi
fi

# 5. Who gets the alerts. The file is kept in the Security project's own bucket and nowhere the pipeline or
# Test can write, because whoever writes it decides who is told.
SETTINGS=envs/security/owner.auto.tfvars
STORED="gs://$BUCKET/settings/owner.auto.tfvars"
ADDRESS_SHAPE='^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
only_the_two_addresses() { # file; Terraform would obey any other line in it too
  py 'import re,sys
line_shape = r"\s*(security_contact_email|notification_email)\s*=\s*\"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\"\s*"
names = []
for line in open(sys.argv[1], encoding="utf-8").read().split("\n"):
    if not line.strip() or line.lstrip().startswith(("#", "//")):
        continue
    match = re.fullmatch(line_shape, line)
    if not match:
        sys.exit(1)
    names.append(match.group(1))
sys.exit(0 if sorted(names) == ["notification_email", "security_contact_email"] else 1)' "$1" 2>/dev/null
}
if g storage ls "$STORED" >/dev/null; then
  g storage cp --quiet "$STORED" "$WORK/owner.auto.tfvars" >/dev/null \
    || die_google "could not read the alert settings; run this script again in a few minutes"
  only_the_two_addresses "$WORK/owner.auto.tfvars" \
    || die "$STORED must hold exactly the two alert address lines. Nothing from it was used"
else
  # Only "there is no such file" may lead to a new one: any other failure must not replace what is there.
  grep -q 'matched no objects' "$WORK/gcloud.err" \
    || die_google "could not look for the alert settings; run this script again in a few minutes"
  address=""
  # A robot account's address receives no mail, so it is not offered.
  if [[ $MEMBER == user:* ]] \
    && ask "Send security alerts to the address you are signed in with? Type yes, or no to give another:"; then
    address=$ACCOUNT
  else
    forget_typed
    printf 'Which e-mail address should receive the alerts? (what you type is not shown) '
    read -rs address || address=""
    say ""
  fi
  [[ $address =~ $ADDRESS_SHAPE ]] \
    || die "that does not look like an e-mail address (type it without quotes); run this script again"
  printf 'security_contact_email = "%s"\nnotification_email     = "%s"\n' "$address" "$address" \
    >"$WORK/owner.auto.tfvars"
  g storage cp --quiet "$WORK/owner.auto.tfvars" "$STORED" >/dev/null \
    || die_google "could not save the alert settings; run this script again in a few minutes"
fi
mv -f "$WORK/owner.auto.tfvars" "$SETTINGS"
chmod 600 "$SETTINGS"
say "ok the alert settings are in place"

# 6. Plan, then hold the plan against the hard rules.
fresh_token() {
  GOOGLE_OAUTH_ACCESS_TOKEN=$(g auth print-access-token) || die_google "could not get a sign-in token"
  export GOOGLE_OAUTH_ACCESS_TOKEN
}
fresh_token
g org-policies list --folder="$FOLDER" --format=json >"$WORK/rules.json" \
  || die_google "could not read the folder's rules; run this script again in a few minutes"
existing_rules=$(py 'import json,sys
names = [p.get("constraint") or p.get("name", "") for p in json.load(sys.stdin)]
print(json.dumps(sorted(n.split("/")[-1] for n in names if n)))' <"$WORK/rules.json")

if ! "$TF" -chdir=envs/security init -input=false -lockfile=readonly -backend-config="bucket=$BUCKET" \
  -backend-config="prefix=security" >"$WORK/init.log" 2>&1; then
  scrub "$WORK/init.log"
  die "Terraform could not start; run this script again in a few minutes"
fi
say "Planning (nothing is changed by this)..."
code=0
# -var beats every settings file, so what was just read from Google is what is used. The saved plan holds them.
"$TF" -chdir=envs/security plan -input=false -lock-timeout=5m -detailed-exitcode -json -out="$WORK/tfplan" \
  -var="project_number=$NUMBER" -var="folder_id=$FOLDER" -var="organization_id=$ORG" \
  -var="existing_rules=$existing_rules" \
  >"$WORK/plan.jsonl" 2>&1 || code=$?
# 0: nothing to change. 2: there are changes. Anything else is an error.
if [ "$code" != 0 ] && [ "$code" != 2 ]; then
  python3 scripts/tf_log.py "$WORK/plan.jsonl"
  die "the plan failed; nothing was changed by Terraform. Run this script again in a few minutes"
fi
"$TF" -chdir=envs/security show -json "$WORK/tfplan" >"$WORK/plan.json" 2>/dev/null || die "could not read the plan"
set -- # from here the arguments are the deletions that are meant, for the check
while IFS= read -r address; do
  [ -z "$address" ] || set -- "$@" --allow-destroy "$address"
done <<<"$ALLOW"
python3 scripts/plan_check.py "$WORK/plan.json" --summary "$@" || die "the plan breaks a hard rule, so it was \
not applied. If a removal marked kept-resource is meant, run again with --allow-destroy and its address"
say "ok the plan passes the hard rules"

# 7. Apply exactly the plan that was checked.
if [ "$code" = 2 ]; then
  say "Expect a 3-minute pause (on purpose, before the central alerts are made). The first run also sends"
  say "you a few alert e-mails (rules being set, temporary rights being removed). Neither is a problem."
  ask "Type yes to make exactly these changes:" || die "you did not say yes, so the plan was not applied"
  fresh_token
  say "Applying (this can take several minutes)..."
  if ! "$TF" -chdir=envs/security apply -input=false -lock-timeout=5m -json "$WORK/tfplan" \
    >"$WORK/apply.jsonl" 2>&1; then
    python3 scripts/tf_log.py "$WORK/apply.jsonl"
    # A new measure takes a while to show in Monitoring; nothing is wrong if that is the only complaint.
    if py 'import json,sys
errors = []
for line in sys.stdin:
    try:
        d = json.loads(line).get("diagnostic", {})
    except ValueError:
        continue
    if d.get("severity") == "error":
        errors.append(d.get("summary", "") + d.get("detail", ""))
sys.exit(0 if errors and all("Cannot find metric" in e for e in errors) else 1)' <"$WORK/apply.jsonl"; then
      die "Google does not see a new measure yet. Run this script again in 10 minutes: it continues"
    fi
    die "the apply did not finish. Run this script again: it continues where it stopped"
  fi
  say "ok applied"
else
  say "ok nothing to change"
fi

# 8. Prove it from what Google itself reports.
proven() { say "ok $*"; }
not_yet() { say "NOT YET $*"; FAILED=$((FAILED + 1)); }
rule_ok() { # project, rule
  g org-policies describe "$2" --project="$1" --effective --format=json >"$WORK/rule.json" || return 1
  py 'import json,sys
rules = json.load(sys.stdin).get("spec", {}).get("rules", [])
if sys.argv[1] == "gcp.resourceLocations":
    allowed = [v for r in rules for v in r.get("values", {}).get("allowedValues", [])]
    good = (bool(allowed) and not any(r.get("allowAll") for r in rules)
            and all(v.lower().replace("in:", "", 1).startswith("me-west1") for v in allowed))
else:
    good = bool(rules) and all(r.get("enforce") is True for r in rules)
sys.exit(0 if good else 1)' "$2" <"$WORK/rule.json" 2>/dev/null
}
say "Checking the result (Google can take a few minutes)..."
PROJECTS=$(g projects list --filter="parent.id=$FOLDER AND parent.type=folder" --format='value(projectId)') \
  || PROJECTS=""
[ -n "$PROJECTS" ] || not_yet "could not list the projects in the folder"
DEADLINE=$((SECONDS + WAIT)) # one shared wait: the rules all spread at the same time
for project in $PROJECTS; do
  for rule in iam.disableServiceAccountKeyCreation storage.publicAccessPrevention gcp.resourceLocations; do
    if wait_until rule_ok "$project" "$rule"; then proven "$project enforces $rule"
    else not_yet "$project does not show $rule as enforced"; fi
  done
done

# A real attempt. The bucket breaks two rules (outside Israel, no key of its own) and Google names either one.
LEFTOVER="$PROJECT-must-fail-$RANDOM$RANDOM"
if g storage buckets create "gs://$LEFTOVER" --project="$PROJECT" --location=europe-west1 \
  --uniform-bucket-level-access --public-access-prevention >/dev/null; then
  not_yet "a bucket outside Israel could still be made in $PROJECT"
  delete_leftover
else
  LEFTOVER=""
  refused_by=$(grep -Eo 'gcp\.(resourceLocations|restrictNonCmekServices)' "$WORK/gcloud.err" || true)
  if [ -n "$refused_by" ]; then
    proven "Google refused a bucket outside Israel (rule: ${refused_by%%$'\n'*})"
  else
    scrub "$WORK/gcloud.err"
    not_yet "could not check that a bucket outside Israel is refused"
  fi
fi

test_log_arrived() {
  g storage ls "gs://$TEST_PROJECT-tf-state" --project="$TEST_PROJECT" >/dev/null || true # something to log
  local found
  found=$(g logging read "logName:\"projects/$TEST_PROJECT/\"" --bucket=tb-access-logs --location=me-west1 \
    --view=_AllLogs --project="$PROJECT" --limit=1 --format='value(logName)') || return 1
  [ -n "$found" ]
}
DEADLINE=$((SECONDS + WAIT))
if wait_until test_log_arrived; then proven "a log entry from $TEST_PROJECT is readable in $PROJECT"
else not_yet "no log entry from $TEST_PROJECT has arrived in $PROJECT"; fi

# 9. Give the rights back before the last line, so that it really is the last.
remove_grants
FINISHED=1
[ "$FAILED" = 0 ] || say "Some checks are NOT YET: run this script again in 10 minutes."
say "Done. Copy everything above and paste it in the chat."
[ "$FAILED" = 0 ]
