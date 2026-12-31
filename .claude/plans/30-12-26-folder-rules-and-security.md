# Rules for the folder, and the Security project (30 December 2026)

Or decided on 30 December 2026 that these two come before the real server goes online. Approved so far: preparing them. Applying them waits for Or's approval of the exact changes.

| Step | What | State |
|---|---|---|
| 1 | Write the rules for the folder and the Security project, test them offline | done |
| 2 | Or approves the changes and merges | done, 30 December |
| 3 | Or runs `scripts/owner_apply.sh` in Cloud Shell and answers its questions | done, 31 December: everything was built |
| 4 | Read the script's proof lines, and see a new alert arrive | done: rules confirmed on all three projects, Test's log readable in Security, the alert for removing the temporary rights arrived by e-mail |
| 5 | Lock the log bucket, so that nobody can delete it or shorten the two years. Permanent, own approval | after a few weeks of real logs |
| 6 | Threat detection (Security Command Center, paid tier) | with the real server |

The first run showed NOT YET for Production: `gcloud` counted the check against the project being checked, and a project with no services switched on refuses that. The script now counts every such check against the Security project.

## Why it is built this way
- **The owner applies it, not the pipeline.** The pipeline belongs to Test and can be changed by whoever can write to the repository. If it could touch the Security project, a stolen GitHub login could also delete the traces. So no service account has any right there.
- **Rules sit on the folder.** All three projects inherit them, a project's own administrator cannot override them, and a project added later has them from its first minute. The right to change them exists only on the organisation.
- **One folder route brings every log of the three projects to one bucket.** Test keeps its own copy as well. The route is set above the projects, so nobody inside a project can switch it off.
- **Changes on the organisation itself are recorded too**, because a right given there reaches all three projects. Nothing else in the organisation is copied.
- **Nothing is taken from Test.** Not even the alert address: whoever could change it there would be the one who gets Security's warnings. The script asks once and keeps the answer in the Security project.
- **In the Security project the rules come last.** The rule that demands our own key also refuses new files, and Terraform's own state is a file. So its bucket gets the key first.
- **AI is blocked as a service**, not address by address: Google answers on more names than a list of addresses usually holds, and none of these projects calls a model.
- **The central alerts use log metrics.** Google's ordinary log alerts only see entries that were born in their own project. The metric keeps the service and the kind of change, not who made it: metrics are stored outside Israel, and a name is personal data. Who did it is in the log.

## Checked against what runs in Test (30 December 2026)
Most of these rules act only on what is made or changed after them. Compared with a read-only copy of Test's settings:

| Rule | Test today |
|---|---|
| Tel Aviv only | every bucket, key, registry, log bucket and the service are in `me-west1` |
| Nothing public | buckets refuse public access, the service is internal only |
| Own keys required, from this folder only | buckets, registry, service and log bucket have them |
| All traffic of the service goes through the private network | it does |
| Sign-in from outside only through GitHub | the one provider is GitHub |
| No key files | none exist |

## Cost
About $2 a month at the start (two hardware keys at about $1 each; the first 50 GiB of logs a month are free). Keys change every 90 days and old versions are kept to read old data, so about $10 a month after a year. Google starts charging for alerts in September 2027 at the earliest: about $1 a month for the three central ones.

## Known limits
- Google's built-in log buckets of existing projects (`_Required`, 400 days) stay in "global". Google sets that when a project is made.
- The rules can be changed by whoever holds the owner's sign-in. The alert tells, it does not prevent.
- The first run may stop at the three central alerts, because Google can take up to 10 minutes to show a new measure. The script waits 3 minutes and says so if that was not enough; running it again finishes.
- Not proven until step 3: that Google accepts every value, and that the route's identity may be given its rights under the organisation's rule against outside accounts. Google's page says accounts tied to the organisation are allowed.
