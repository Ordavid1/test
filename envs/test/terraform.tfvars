project_id     = "test-519219"
project_number = "574718743264"

# The repository whose pipeline may sign in. Renaming the repository breaks the sign-in on purpose.
github_repository    = "Ordavid1/test"
github_repository_id = "1517207217"

# The public address of the design service. Its two DNS records are added by hand (output dns_records_to_add).
front_door_enabled = true
domain             = "design-test.orda-studio.dev"
# The web attack rules only record for the first days; set to false once the logs show no false alarms.
waf_preview = true
