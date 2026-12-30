# ==============================================================================
# credentials.tf - the database password and the secret that holds it
# ==============================================================================

# No special characters: the password passes through a shell on the VM.
resource "random_password" "sqlserver" {
  length      = 24
  special     = false
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
}

resource "google_secret_manager_secret" "sqlserver_secret" {
  secret_id = "sqlserver-credentials"

  replication {
    auto {}
  }
}

# Everything a client needs to sign in, in one place.
resource "google_secret_manager_secret_version" "sqlserver_secret_version" {
  secret = google_secret_manager_secret.sqlserver_secret.id

  secret_data = jsonencode({
    username = "sqlserver"
    password = random_password.sqlserver.result
    endpoint = local.db_host
  })
}
