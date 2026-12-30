# ==============================================================================
# sqlserver.tf - Cloud SQL for SQL Server 2025 and its private DNS name
# ==============================================================================

resource "google_sql_database_instance" "sqlserver" {
  name             = "sqlserver-instance"
  database_version = "SQLSERVER_2025_STANDARD"
  region           = local.region
  root_password    = random_password.sqlserver.result

  settings {
    # Enterprise is the cheaper of Cloud SQL's own two editions. It is
    # not the SQL Server edition, which is Standard.
    edition = "ENTERPRISE"

    # 2 vCPU, 7.5 GB. The licence is charged for at least 4 cores, so a
    # smaller machine would save very little.
    tier              = "db-custom-2-7680"
    availability_type = "ZONAL"
    user_labels       = local.labels

    disk_type             = "PD_SSD"
    disk_size             = 20
    disk_autoresize       = true
    disk_autoresize_limit = 50

    ip_configuration {
      ipv4_enabled    = false
      private_network = google_compute_network.sqlserver_vpc.self_link

      # The server turns away any client that does not use TLS. The
      # provider always sends the older require_ssl too, and Google rejects
      # the pair unless they agree.
      ssl_mode    = "ENCRYPTED_ONLY"
      require_ssl = true
    }

    # Seven days of logs lets you restore to any moment in that week.
    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = true
      transaction_log_retention_days = 7

      backup_retention_settings {
        retained_backups = 7
        retention_unit   = "COUNT"
      }
    }

    maintenance_window {
      day          = 7
      hour         = 3
      update_track = "stable"
    }
  }

  # So destroy.sh works. Turn it on for a database you care about.
  deletion_protection = false

  depends_on = [google_service_networking_connection.private_vpc_connection]
}

# ==============================================================================
# PRIVATE DNS
# ==============================================================================
# A stable name for the instance, whose address changes on every rebuild.
# Only machines in this VPC can resolve it.

resource "google_dns_managed_zone" "private_dns" {
  name        = "internal-sqlserver-zone"
  dns_name    = "internal.sqlserver-zone.local."
  description = "Private DNS zone for internal SQL Server database"
  visibility  = "private"

  private_visibility_config {
    networks {
      network_url = google_compute_network.sqlserver_vpc.id
    }
  }
}

resource "google_dns_record_set" "sqlserver_dns" {
  name         = "${local.db_host}."
  type         = "A"
  ttl          = 300
  managed_zone = google_dns_managed_zone.private_dns.name
  rrdatas      = [google_sql_database_instance.sqlserver.private_ip_address]
}
