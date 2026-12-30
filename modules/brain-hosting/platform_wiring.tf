# Ours, not part of the server team's module: the other files here are their copy, unchanged, and a newer drop
# replaces them and leaves this one. These read-only outputs let the platform's tests see what was wired to what.
# If a newer drop renames a resource, validate fails here, and the tests that lean on it need another look.

output "wiring_grants" {
  description = "Every grant made to the service, by short name: what it is on, the role and who holds it."
  value = {
    sign            = { on = google_kms_crypto_key_iam_member.sign.crypto_key_id, role = google_kms_crypto_key_iam_member.sign.role, member = google_kms_crypto_key_iam_member.sign.member }
    read_public_key = { on = google_kms_crypto_key_iam_member.read_public_key.crypto_key_id, role = google_kms_crypto_key_iam_member.read_public_key.role, member = google_kms_crypto_key_iam_member.read_public_key.member }
    state           = { on = google_storage_bucket_iam_member.state.bucket, role = google_storage_bucket_iam_member.state.role, member = google_storage_bucket_iam_member.state.member }
    records_read    = { on = google_storage_bucket_iam_member.records_read.bucket, role = google_storage_bucket_iam_member.records_read.role, member = google_storage_bucket_iam_member.records_read.member }
  }
}

output "wiring_record_writers" {
  value = { for name, grant in google_storage_bucket_iam_member.records_write : name => grant.member }
}

output "wiring_signing_key" {
  value = {
    id                         = google_kms_crypto_key.signing.id
    key_ring                   = google_kms_crypto_key.signing.key_ring
    algorithm                  = google_kms_crypto_key.signing.version_template[0].algorithm
    protection_level           = google_kms_crypto_key.signing.version_template[0].protection_level
    destroy_scheduled_duration = google_kms_crypto_key.signing.destroy_scheduled_duration
  }
}

output "wiring_buckets" {
  value = {
    for short, bucket in { state = google_storage_bucket.state, records = google_storage_bucket.records } : short => {
      location                   = bucket.location
      kms_key_id                 = bucket.encryption[0].default_kms_key_name
      public_access_prevention   = bucket.public_access_prevention
      uniform_access             = bucket.uniform_bucket_level_access
    }
  }
}
