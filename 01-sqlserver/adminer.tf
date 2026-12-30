# ==============================================================================
# adminer.tf - the VM that loads Pagila and serves Adminer
# ==============================================================================

# The family always points at the newest patched 26.04 image.
data "google_compute_image" "ubuntu_latest" {
  family  = "ubuntu-2604-lts-amd64"
  project = "ubuntu-os-cloud"
}

# No service account: the VM never calls a Google API, so it gets no
# Google credentials for anyone who breaks in to steal.
resource "google_compute_instance" "adminer_vm" {
  name         = "adminer-vm"
  machine_type = "e2-small"
  zone         = local.zone

  tags = ["sqlserver-allow-ssh", "sqlserver-allow-http"]

  boot_disk {
    initialize_params {
      image  = data.google_compute_image.ubuntu_latest.self_link
      labels = local.labels
    }
  }

  network_interface {
    network    = google_compute_network.sqlserver_vpc.id
    subnetwork = google_compute_subnetwork.sqlserver_subnet.id
    access_config {}
  }

  metadata_startup_script = templatefile(
    "./scripts/adminer.sh.template",
    {
      DBENDPOINT = local.db_host
      DBUSER     = "sqlserver"
      DBPASSWORD = random_password.sqlserver.result
      DBCACERT   = google_sql_database_instance.sqlserver.server_ca_cert[0].cert
    }
  )

  # The first boot loads Pagila through this name, so it must exist first.
  depends_on = [google_dns_record_set.sqlserver_dns]
}
