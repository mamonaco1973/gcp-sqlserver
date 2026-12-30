# ==============================================================================
# main.tf - providers and the values every other file shares
#
# Terraform signs in with the service account key in ../credentials.json,
# which .gitignore keeps out of the repository.
# ==============================================================================

terraform {
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 5.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

locals {
  credentials = jsondecode(file("../credentials.json"))

  region = "us-central1"
  zone   = "us-central1-a"

  # The private DNS name clients use. The zone below serves it.
  db_host = "sqlserver.internal.sqlserver-zone.local"

  # On everything that takes labels, so billing can be split by lab.
  labels = { lab = "gcp-sqlserver" }
}

provider "google" {
  project        = local.credentials.project_id
  credentials    = file("../credentials.json")
  default_labels = local.labels
}

# Version 4 on purpose: it removes the peering at once. Version 5 asks a
# different API, which can refuse long after the Cloud SQL instance is gone.
provider "google-beta" {
  project     = local.credentials.project_id
  credentials = file("../credentials.json")
}
