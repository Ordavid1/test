# Test project: build plan (29 December 2026)

Project `test-519219`, Tel Aviv (`me-west1`) only. Same code later builds Production. Or approved steps 1 to 4 on 30 December 2026, with the repository public for now.

| Step | What | State |
|---|---|---|
| 1 | Foundation: services, hardware-held keys, access log kept two years, private network with no internet access, storage, alerts, the service with Google's placeholder page | done 30 December 2026: 69 resources, and a second plan found nothing to change |
| 2 | Terraform's state moves from the local disk to its bucket | done 30 December 2026 |
| 3 | Repository Ordavid1/test (public for now), keyless GitHub sign-in, image registry | done 30 December 2026: 54 more resources, for Ordavid1/test (id 1517207217). Both sign-ins work: the read-only one on the pull request, the apply one on the merge, which found nothing to change |
| 4 | Sign-in through GitHub proven, then every right of the setup identity removed | done 30 December 2026: the key is deleted, Editor and every admin role are removed, and a new sign-in with the old key is refused. Four time-limited grants that only let the identity hand out listed roles end by themselves on 1 January 2027; nobody can sign in to use them |
| 5 | The real server (needs the finished 0.5.0 of the core) and the front door | waits for the core and a domain name. Its key, buckets and grants are already in step 1 |
| 6 | Organisation rules, spending alert, log lock | need rights outside this project |

## Checks after step 1 (30 December 2026)
| Check | Result |
|---|---|
| A second plan shows no changes | passed |
| Alerts really fire | 7 of 10 fired for real: access rights, firewall, encryption keys, access logging, log settings, bucket access, and one firm seeing another's record (with a test entry). Not triggered: new owner or editor, new key file, changed organisation rule |
| Entries reach the log bucket | shown by the seventh alert, which Google only raises for an entry stored in a bucket, and ours is the only one that takes it. Reading the entries needs a role the build doesn't have |
| Log bucket, three storage buckets and the service use our own keys | passed, all in `me-west1`; storage refuses public access |
| The service has no address on the internet | passed: internal only, its default address is switched off |
| The service may sign, write shared state and only read licence records | the grants are exactly these. To be proven in use when the real server starts |

## Access used for the build
The build uses a temporary setup identity whose extra roles end by themselves. Step 4 removes the identity's remaining rights and proves that only the keyless pipeline is left.

The role to change access is limited to the roles this plan grants or removes (four lists, because Google accepts ten roles per list). It cannot make anyone an owner. The custom role `tbBucketAccessViewer` is made by the owner and then imported, so the setup identity never needs the right to edit roles.

## Cannot be undone
- Google never deletes key rings and key names. They stay in the project for good, even when the keys are destroyed.
- The log bucket is not locked in step 1. Locking it (step 6) is permanent and gets its own approval.

## Step 3, in this order
- Written and tested offline, never run on GitHub: `.github/`, `scripts/plan_check.py`, `scripts/tf_log.py`. The check accepts this plan: 123 to create, 0 refused, 5 warnings about values only known after the apply.
- The repository is public for now (Or's decision, 30 December 2026). The server's code, its rules, its handbook and the owner's address stay out of it. The address reaches the pipeline through `owner.auto.tfvars`, kept in the Terraform state bucket.
- Add `github_repository` and `github_repository_id` to `envs/test/terraform.tfvars`, adopt the custom role, apply. Use an `import` block and remove it afterwards: the `terraform import` command stops at `count` values it cannot work out.
- First pull request: the planner reads everything it needs. First run on main: the applier, inside an open window.
- Lock the main branch. Whoever can push to main can start the applier and the deployer. Done 30 December 2026: a pull request with four passing checks, no bypass for anyone.

## Review of the first pull request (30 December 2026)
Claude's review, in place of Codex, which stopped with an error. 14 points, all confirmed.

| Point | Fix |
|---|---|
| The rate limit let normal traffic skip the web attack rules (front door, not on yet) | attack rules come first |
| Organisation rules came after the Compute API on a new project | order fixed; the rule also has to be set above the project beforehand, because it takes minutes to work |
| The plan check let through roles that amount to full control | newer basic roles, roles that act as others, and own roles with such permissions are refused |
| No alert when someone may act as a service account (the real log showed 5 such grants) | the alert now matches every service's name for the call |
| Main was not locked | locked |
| The plan check refused the planned front door | allowed only behind the load balancer |
| Re-running an old apply could bring old code back | every run takes the newest main |
| Data could be placed in "global", or wherever Google chooses | refused for logs, secrets, search and chat data, and global load balancers |
| The front door could fail on a new project, or when the domain changes | both fixed |
| Deleting the log route or audit setting passed the check, and so did dropping a key from the state | refused |
| The apply identity could write the whole state bucket at any time | it writes only under `platform/`, and reads the rest |
| The dependency audit is green without checking anything | it says so now; it starts working with the first package file |
| Not every file asked for the owner's review | every file does |

Five of these change the Test project: two alerts, and three grants on the state bucket. They are applied by the setup identity before the merge, because a pipeline that changes its own right to write the state can lock itself out halfway.

## Found while building
- The firewall alert also fired when somebody only read the firewall, which every plan does (3 of the 15 emails of 30 December 2026). Fixed in the second pull request, which is also the first change the pipeline applies itself, inside a change window.
- The organisation-rule alert missed changes made through Google's older interface, which logs under another service. Fixed in the same pull request. It sees rules set on this project only: changes on the folder or the organisation are logged there, and need a collector in the Security project.
- The organisation rule that blocks new service account keys (`iam.disableServiceAccountKeyCreation`) was off on 30 December 2026. The owner turns it on for the whole folder.
- Switching on the Compute API made Google add a `default` network that allows SSH and RDP from the whole internet. It was empty and was deleted on 30 December 2026. For Production and Security, the organisation rule `compute.skipDefaultNetworkCreation` (module `org-guardrails`) has to be on before that API is.
- To tidy in the first pull request: the firewall rule `allow-inside-subnet` speaks of a database endpoint that no longer exists. Check whether the rule is still needed.
- The firewall alert was seen to open 28 seconds after a real firewall event (30 December 2026). An event 90 seconds after the alert was created raised nothing, so give a new alert about five minutes before trusting it.
- Google only matches log entries that some sink sends to a log bucket. Ours go to `tb-access-logs`, so the exclusion on `_Default` does not silence alerts.
