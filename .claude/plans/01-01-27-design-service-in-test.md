# The design service in Test (1 January 2027)

The service (package 0.9.0) goes online in `test-519219` at https://design-test.orda-studio.dev/mcp. Its package, rules
and knowledge base stay out of this repository.

| Step | Who | What | State |
|---|---|---|---|
| 1 | Claude | Hosting module brought up to 0.9.0, front door on in Test with attack rules on watch, `scripts/owner_service.sh` and its tests | written and tested offline; in review |
| 2 | Claude | Merge, once Or approves and the checks pass | waits for 1 |
| 3 | Or | Make the Google sign-in client (README, "Releasing the server to Test"). Can be left for later: licence keys work without it | waits |
| 4 | Or | Upload the package zip to Cloud Shell | waits |
| 5 | Or | Run `scripts/owner_service.sh`, answer its questions, paste the output back | waits for 2 and 4 |
| 6 | Claude | Add the DNS records at the provider of `orda-studio.dev` | waits for 5 |
| 7 | Claude | Check that the address answers over HTTPS (the certificate comes only after the records) and that `/healthz` replies | waits for 6 |
| 8 | Or | Connect Claude to the address and sign in | waits for 7 |
| 9 | Claude and Or | After some days of real calls: read what the attack rules would have blocked, then set `waf_preview = false` | waits for 8 |

## What the first real run has to show
Nothing below was tried against Google. Terraform has also never run on `envs/test` with a person's sign-in.
- The plan is accepted: front door, web firewall (Cloud Armor quota in a new project) and certificate.
- The service starts with the hardware-held key and both buckets.
- "Continue with Google": the service has no way out to the internet except Google's private path, and it is not known
  whether Google answers `www.googleapis.com/oauth2/v3/certs` there. If it does not, the page offers the licence key,
  and the network needs one rule for that name.
- The licence tool signs in with Cloud Shell's application default credentials.

## Before real customers
- The package's Dockerfile names its base image by tag and installs packages without hashes. Pin both.
- Changing the signing key is not built.
