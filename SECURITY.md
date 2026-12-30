# Security

## Reporting a problem

If you believe you have found a security or privacy problem here, use GitHub's private vulnerability reporting
(the **Security** tab, then **Report a vulnerability**). Please do not open a public issue and do not include real
personal data in your report.

## How this repository is protected

- The main branch is meant to change only through a pull request that passes the checks.
- No real personal data and no passwords, keys or tokens may be stored here.
- The pipeline signs in to the cloud account with a token that lasts minutes. There is no stored cloud key.
- Every infrastructure change is planned and checked against the hard rules before it can merge.
- The pipeline can change infrastructure only while the owner has a change window open.
