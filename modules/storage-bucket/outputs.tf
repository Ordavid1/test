output "name" {
  value = google_storage_bucket.this.name
}

output "url" {
  value = google_storage_bucket.this.url
}

output "location" {
  value = google_storage_bucket.this.location
}

output "object_users" {
  description = "Who may read and write files, by short name."
  value       = { for name, grant in google_storage_bucket_iam_member.user : name => grant.member }
}

output "object_viewers" {
  description = "Who may only read files, by short name."
  value       = { for name, grant in google_storage_bucket_iam_member.viewer : name => grant.member }
}

output "prefix_writers" {
  description = "Who may read and write files under a prefix only, by short name."
  value       = { for name, grant in google_storage_bucket_iam_member.prefix_writer : name => { member = grant.member, prefix = var.prefix_writers[name].prefix } }
}
