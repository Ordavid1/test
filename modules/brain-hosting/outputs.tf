output "service_env" {
  description = "The settings the service reads. They are names, not secrets, so they go in as plain settings. Ready only after the grants exist, which is why this output waits for them."
  value = merge({
    TB_SIGNING_KMS_KEY    = data.google_kms_crypto_key_version.signing.name
    TB_SIGNING_PROTECTION = var.signing_protection_level
    TB_STATE_BUCKET       = google_storage_bucket.state.name
    TB_RECORDS_BUCKET     = google_storage_bucket.records.name
    TB_FREE_ACCOUNTS      = var.free_accounts ? "on" : "off"
    },
    var.google_client_id == "" ? {} : { TB_GOOGLE_CLIENT_ID = var.google_client_id },
    var.service_name == "" ? {} : { TB_SERVICE_NAME = var.service_name },
  )

  depends_on = [
    google_kms_crypto_key_iam_member.sign,
    google_kms_crypto_key_iam_member.read_public_key,
    google_storage_bucket_iam_member.state,
    google_storage_bucket_iam_member.records_read,
  ]
}

output "signing_key_version" {
  description = "The full name of the key version the service signs with."
  value       = data.google_kms_crypto_key_version.signing.name
}

output "signing_public_key_pem" {
  description = "The public key to pin in the plugin and in each customer's repository. It is not a secret."
  value       = one(data.google_kms_crypto_key_version.signing.public_key[*].pem)
}

output "state_bucket" {
  value = google_storage_bucket.state.name
}

output "records_bucket" {
  value = google_storage_bucket.records.name
}
