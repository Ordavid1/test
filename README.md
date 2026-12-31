# Vendor platform for the brain

Google Cloud for one small rules-only service, in me-west1 only, with no service account key files.

## Layout

- `modules/platform`: the whole platform, driven by variables. Every environment calls it.
- `modules/brain-hosting`: the server team's own Terraform for the signing key (HSM, P-384), the shared bucket
  `<project_id>-brain-state`, the licence records bucket `<project_id>-brain-records` and the service's grants on
  them. Their Terraform files are copied unchanged, so a newer version is dropped in over them; only `platform_wiring.tf` is
  ours. The shared bucket keeps no old versions and no deleted files, on purpose: its handbook lives with the
  server's code.
- The other folders in `modules/` are copied from the template base (`kms`, `storage-bucket` and `run-service`
  gained a few read-only outputs, so that tests can see the wiring).
- `modules/security`: the Security project and the rules on the folder that holds the three projects. One home for
  every log, which neither the server nor the pipeline can reach.
- `envs/security`: the root for `modules/security`. The owner applies it, never the pipeline (see below).
- `envs/test`: the Test environment. Project values are in `terraform.tfvars`. The owner's e-mail addresses (who
  gets alerts) are in `owner.auto.tfvars`, which is not in the repository: the pipeline fetches it from
  `gs://<project_id>-tf-state/settings/test/`, and a local run needs a copy in `envs/test`.

## Phases

1. First apply, local state: APIs, keys, logs, network, buckets, service (placeholder image), alerts.
2. Move state to `<project_id>-tf-state` (see `envs/test/backend.tf`).
3. Turn on as needed: `github_repository` + `github_repository_id` (pipeline sign-in and image registry),
   `front_door_enabled` + `domain` (public load balancer), `guardrails_enabled` (organisation policies; needs a
   right granted at organisation level).

Until the front door is on, nothing outside the network can call the service.

The signing key and the encryption keys have `prevent_destroy`, so `terraform destroy` stops at them. That is meant.

## How a change travels

1. **Pull request.** `tb-infrastructure.yml` formats, validates and tests everything with no cloud account.
2. **Plan.** The same run plans `envs/test` with a read-only identity and `scripts/plan_check.py` checks the plan
   against the hard rules. A pull request from a fork gets the tests only, so read it before trusting it.
3. **Merge.** The owner reviews and merges into `main`.
4. **Change window.** The owner opens one with their own sign-in, for only what this change needs. It closes by
   itself after an hour. Owner, editor, key administration, log settings and roles that change who has access are
   never given to the pipeline; the owner makes such a change with their own sign-in. For an alert it takes two
   rights, because a log alert also has a matching rule in Logging. The ready-made role for that can also change
   log routes, so a role with just the five permissions for the rules is made once per project:

       gcloud iam roles create tbAlertRules --project=PROJECT --title="tb alert rules" --stage=GA --format=none \
         --permissions=logging.notificationRules.create,logging.notificationRules.delete,logging.notificationRules.get,logging.notificationRules.list,logging.notificationRules.update

   Then, each time:

       for role in roles/monitoring.alertPolicyEditor projects/PROJECT/roles/tbAlertRules; do
         gcloud projects add-iam-policy-binding PROJECT --format=none \
           --member=serviceAccount:tb-applier@PROJECT.iam.gserviceaccount.com --role="$role" \
           --condition="title=tb-window,expression=request.time < timestamp('2027-01-05T14:00:00Z')"
       done
5. **Apply.** `tb-apply.yml` plans again, checks that plan and applies exactly that plan. If it ran before the
   window was open, run it again from the Actions tab.

Run logs show counts and resource addresses only. To read a full plan, make it on your own machine. A change that
deletes, replaces or forgets a key, bucket, log bucket, log route, audit setting, sign-in pool or service account
is refused by the pipeline; the owner applies it, after `plan_check.py --allow-destroy ADDRESS` on their own plan.

The workflows take their settings from `envs/test/pipeline.env`. Before they can be used in an environment, phase 2
and the pipeline sign-in from phase 3 are applied there and `owner.auto.tfvars` is in the state bucket.

## Folder rules and the Security project

The pipeline has no rights here, on purpose: whoever could reach it could also wipe the traces. A change still goes
through a pull request with the same offline tests. After the merge the owner opens
[Cloud Shell](https://shell.cloud.google.com) with their own admin sign-in and runs:

    git clone -q https://github.com/Ordavid1/test tb; cd tb && git fetch -q && git checkout -q COMMIT && bash scripts/owner_apply.sh

COMMIT is the reviewed commit that was merged. The script acts with full rights, so the version is named and not
simply the newest.

The script asks before every change. It gives that sign-in the two rights it needs for one hour, shows what would
change, checks the plan with `plan_check.py` and applies exactly that plan. Then it proves the result: the rules are
in force in every project, a bucket outside Tel Aviv is refused, and a log entry from Test can be read in the Security
project. It can be run again at any time, and then continues where it stopped.

Who gets the alerts is asked once and kept in the Security project's own bucket, never read from Test: whoever
decides that decides who is warned.

## Check

The checks need Terraform 1.11 or newer (the tests use `override_during`); run with 1.13.5.

    TERRAFORM=/path/to/terraform scripts/check.sh

Never run `terraform apply` without an approved plan.
