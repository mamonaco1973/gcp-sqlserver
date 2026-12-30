# ==============================================================================
# networking.tf - VPC, firewall and the private link to Cloud SQL
# ==============================================================================

resource "google_compute_network" "sqlserver_vpc" {
  name                    = "sqlserver-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "sqlserver_subnet" {
  name          = "sqlserver-subnet"
  ip_cidr_range = "10.0.0.0/24"
  region        = local.region
  network       = google_compute_network.sqlserver_vpc.id
}

# ==============================================================================
# FIREWALL
# ==============================================================================

# Open to the internet so the lab works from any browser. Narrow
# source_ranges to your own address for anything more than a lab.
resource "google_compute_firewall" "allow_http" {
  name    = "sqlserver-allow-http"
  network = google_compute_network.sqlserver_vpc.id

  allow {
    protocol = "tcp"
    ports    = ["80"]
  }

  source_ranges = ["0.0.0.0/0"]
  target_tags   = ["sqlserver-allow-http"]
}

# Google's IAP range only: SSH needs a Google sign-in, not just a key, and
# port 22 is closed to the internet.
resource "google_compute_firewall" "allow_ssh" {
  name    = "sqlserver-allow-ssh"
  network = google_compute_network.sqlserver_vpc.id

  allow {
    protocol = "tcp"
    ports    = ["22"]
  }

  source_ranges = ["35.235.240.0/20"]
  target_tags   = ["sqlserver-allow-ssh"]
}

# ==============================================================================
# PRIVATE SERVICE ACCESS
# ==============================================================================
# Cloud SQL runs in a Google-owned network. Peering gives it an address
# from this reserved range, which is how it works with no public IP.

resource "google_compute_global_address" "private_ip_alloc" {
  name          = "sqlserver-private-ip-alloc"
  purpose       = "VPC_PEERING"
  address_type  = "INTERNAL"
  prefix_length = 16
  network       = google_compute_network.sqlserver_vpc.id
}

resource "google_service_networking_connection" "private_vpc_connection" {
  provider = google-beta

  network                 = google_compute_network.sqlserver_vpc.id
  service                 = "servicenetworking.googleapis.com"
  reserved_peering_ranges = [google_compute_global_address.private_ip_alloc.name]
}
