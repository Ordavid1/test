output "key_ring_id" {
  value = google_kms_key_ring.this.id
}

output "key_ids" {
  description = "Key id by purpose. Ready to use only after the grants exist, which is why this output waits for them."
  value       = { for purpose, key in google_kms_crypto_key.this : purpose => key.id }

  depends_on = [google_kms_crypto_key_iam_member.use]
}

output "location" {
  value = google_kms_key_ring.this.location
}

output "protection_levels" {
  description = "Where each key is held, by purpose: SOFTWARE or HSM."
  value       = { for purpose, key in google_kms_crypto_key.this : purpose => key.version_template[0].protection_level }
}
