# SQL Server on GCP: Cloud SQL for SQL Server 2025 with Adminer

A private **Cloud SQL for SQL Server 2025** instance (Standard edition,
license included), built with Terraform and loaded with a SQL Server port of
the [Pagila](https://github.com/mamonaco1973/pagila-sqlserver) sample
database. The instance has no public address, yet you query it from your
browser: an **Adminer** VM in the same network is the way in, and it talks to
the database over an encrypted connection.

![Adminer](adminer.png)

| Piece | Where | Role |
|---|---|---|
| **Cloud SQL for SQL Server** | private IP, peered to `sqlserver-vpc` | `sqlserver-instance`, SQL Server 2025 Standard, `db-custom-2-7680` (2 vCPU, 7.5 GB), 20 GB SSD growing to 50 GB, zonal, 7 days of backups and point-in-time recovery, TLS required |
| **Private service access** | `sqlserver-vpc` | a reserved /16 range peered to Google's service network, which is where the instance's private IP comes from |
| **Cloud DNS private zone** | visible to `sqlserver-vpc` | `sqlserver.internal.sqlserver-zone.local`, pointing at the instance |
| **adminer-vm** | `sqlserver-subnet`, public IP | Ubuntu 26.04, `e2-small`; loads Pagila with `sqlcmd`, then serves Adminer with the PHP SQL Server drivers |
| **Secret Manager** | global | `sqlserver-credentials`: username, password, endpoint |

## Architecture

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="architecture-dark.svg">
  <img alt="A browser reaches adminer-vm, an Ubuntu 26.04 VM with a public IP, over HTTP. At boot the VM clones the Adminer fork and the Pagila scripts from GitHub, loads Pagila into Cloud SQL for SQL Server 2025 and serves Adminer, which connects on port 1433 over TLS. The instance has no public IP: it is reached over VPC peering on a private address, and a private Cloud DNS zone gives that address a name. The password is in Secret Manager." src="architecture-light.svg">
</picture>

Regenerate with `python3 make_diagram.py`.

- **`01-sqlserver/`** is the whole stack: the VPC (`sqlserver-vpc`) with
  `sqlserver-subnet` (10.0.0.0/24), the firewall rules, the private service
  access range and peering, the Cloud SQL instance, the private DNS zone, the
  secret, and the Adminer VM.
- Everything that takes labels carries `lab = gcp-sqlserver`.

## Versions

| Component | Version |
|---|---|
| SQL Server | 2025 Standard (`SQLSERVER_2025_STANDARD`); `ProductVersion` 17.0.5045.3 when tested. Google picks and patches the build, so it can't be pinned |
| Adminer VM | Ubuntu 26.04 LTS (newest image in Google's `ubuntu-2604-lts-amd64` family) |
| PHP | 8.5 (Ubuntu package) |
| Microsoft ODBC / tools | `msodbcsql18` 18.7.2.1, `mssql-tools18` 18.7.1.1 (Microsoft's 26.04 repo) |
| PHP drivers | `sqlsrv` and `pdo_sqlsrv` 5.13.3, built with `pecl` |
| Adminer | [`azure-adminer`](https://github.com/mamonaco1973/azure-adminer) fork, pinned to commit `e6f63da8` |

## How it boots

1. Terraform builds the network and the peering, then the SQL Server
   instance. It generates a 24-character password for Cloud SQL's built-in
   `sqlserver` user and puts it in Secret Manager.
2. The Adminer VM adds Microsoft's Ubuntu 26.04 package repository and
   installs `msodbcsql18` and `mssql-tools18`. It installs the instance's own
   server CA into the system trust store, so `sqlcmd` can verify the
   certificate (ODBC Driver 18 encrypts by default).
3. It clones
   [`pagila-sqlserver`](https://github.com/mamonaco1973/pagila-sqlserver)
   and runs its four scripts with `sqlcmd`: create the `pagila` database,
   then the tables, the data, and the views, functions and indexes.
4. It installs Apache and PHP, builds the `sqlsrv` / `pdo_sqlsrv` drivers
   with `pecl` (Ubuntu doesn't package them, hence the compiler), checks out
   the pinned Adminer commit into `/var/www/html`, and redirects `/` to
   `/adminer`. Everything is logged to `/var/log/adminer-setup.log`.
5. `validate.sh` waits for the boot script to finish, then runs 16 checks.

### Build order and time

A full `./apply.sh` takes about **15 to 20 minutes**. The VM's first boot varies
most; this is a 15-minute run:

| Step | Finishes after | Time |
|---|---|---|
| Checks, APIs, Terraform init | ~0:30 | 30 s |
| VPC, subnet, firewall, DNS zone, secret | ~1:00 | 30 s |
| Private service access peering | ~1:25 | ~20 s |
| Cloud SQL for SQL Server | ~7:00 | ~6 min |
| Adminer VM | ~7:30 | ~25 s, waits for Cloud SQL |
| Boot script: drivers, Pagila, Adminer | ~15:00 | ~7 min, the longest step |
| `validate.sh` checks | ~15:15 | ~10 s |

## Security

```
internet ─80─▶ adminer-vm ─1433, TLS─▶ Cloud SQL (private IP, peered)
```

| Firewall rule | Port | From | Applies to |
|---|---|---|---|
| `sqlserver-allow-http` | tcp 80 | anywhere | adminer-vm |
| `sqlserver-allow-ssh` | tcp 22 | `35.235.240.0/20`, Google's IAP range | adminer-vm |

- The instance has **no public IP**. Only machines in `sqlserver-vpc` can
  reach it, and only they can resolve its name.
- The instance **refuses unencrypted connections**
  (`ssl_mode = ENCRYPTED_ONLY`).
- `sqlcmd` verifies the server certificate against the instance's own CA. The
  certificate carries a name Google generates (`….sql.goog`), not the private
  DNS name, so the VM reads that name from the certificate at first boot and
  passes it with `-F`. `validate.sh` also proves a wrong name is refused.
- Adminer (the fork) always encrypts, but trusts the server certificate
  without checking it.
- SSH goes through Identity-Aware Proxy, so it needs a Google sign-in with
  access to the project.
- The VM has no service account, so it holds no Google credentials.
- The password is in Secret Manager. It is also on the VM in
  `/root/.sqlserver.env` (mode 600) and in the VM's startup script metadata.

## Prerequisites

* [A Google Cloud Account](https://console.cloud.google.com/)
* [Install gcloud CLI](https://cloud.google.com/sdk/docs/install)
* [Install Terraform](https://developer.hashicorp.com/terraform/install)
* `jq` and `curl`

Put a service account key in the repository root as `credentials.json`.
Terraform uses it, and `check_env.sh` activates it and runs `api_setup.sh`,
which enables the APIs the build needs. If this is your first time watching
our content, we recommend starting with this video:
[GCP + Terraform: Easy Setup](https://youtu.be/3spJpYX4f7I).

## Cost

About **$0.68 an hour** (about $16 a day) at list price in `us-central1`:

| Item | Per hour |
|---|---|
| SQL Server Standard license, 4 cores at $0.13 | $0.520 |
| Cloud SQL 2 vCPU at $0.0413 | $0.083 |
| Cloud SQL 7.5 GB memory at $0.007 | $0.053 |
| Compute Engine `e2-small` | $0.017 |
| VM public IPv4 address | $0.005 |
| Storage (20 GB SSD for Cloud SQL, 10 GB VM disk) | $0.005 |

The license is most of it. Google charges for at least **4 cores** however
small the instance is, so 2 vCPU pays the same license as 4. Run
`./destroy.sh` when you finish.

## Deploy

```bash
git clone https://github.com/mamonaco1973/gcp-sqlserver.git
cd gcp-sqlserver
./apply.sh       # check_env.sh, terraform apply, validate.sh
```

Everything deploys to `us-central1`. `apply.sh` ends by running
`validate.sh`:

```
#   Check              Result                                               Status
--  ------------------ ---------------------------------------------------- ------
1   Cloud SQL status   sqlserver-instance RUNNABLE                          PASS
2   Engine version     SQLSERVER_2025_STANDARD                              PASS
3   Not public         address types: PRIVATE                               PASS
4   TLS required       sslMode = ENCRYPTED_ONLY                             PASS
5   Backups            daily true, point-in-time true, 7 days               PASS
6   SSH                port 22 from 35.235.240.0/20 (Google IAP) only       PASS
7   Secret             sqlserver-credentials: endpoint,password,username    PASS
8   Private DNS        sqlserver.internal... -> 10.143.0.3                  PASS
9   First boot         PHP drivers built, Adminer installed                 PASS
10  Ubuntu             Adminer VM runs Ubuntu 26.04                         PASS
11  Adminer page       HTTP 200 from 203.0.113.10                           PASS
12  @@VERSION          SQL Server 2025, ProductVersion 17.0.5045.3          PASS
13  Encryption         encrypt_option = TRUE                                PASS
14  Certificate        verified by sqlcmd; a wrong name is refused          PASS
15  Pagila             film 1000, actor 200, rental 16044                   PASS
16  Adminer login      sqlserver -> pagila tables listed                    PASS

NOTE: All 16 checks passed.
```

## Try it

1. Get the password from Secret Manager:

   ```bash
   gcloud secrets versions access latest --secret=sqlserver-credentials \
     | jq -r .password
   ```

2. Open the Adminer URL and sign in with System **MS SQL**, Server
   `sqlserver.internal.sqlserver-zone.local`, user `sqlserver`, that password,
   and database `pagila`.
3. Run the sample queries from **SQL command**:

   ```sql
   SELECT TOP 100
       f.title AS film_title,
       a.first_name + ' ' + a.last_name AS actor_name
   FROM film f
   JOIN film_actor fa ON f.film_id = fa.film_id
   JOIN actor a ON fa.actor_id = a.actor_id
   ORDER BY f.title, actor_name;
   ```

   ```sql
   SELECT TOP 100
       f.title,
       STRING_AGG(a.first_name + ' ' + a.last_name, ', ') AS actor_names
   FROM film f
   JOIN film_actor fa ON f.film_id = fa.film_id
   JOIN actor a ON fa.actor_id = a.actor_id
   GROUP BY f.title
   ORDER BY f.title;
   ```

4. Or use `sqlcmd` on the Adminer VM:

   ```bash
   gcloud compute ssh adminer-vm --zone us-central1-a --tunnel-through-iap
   sudo -i
   set -a; . /root/.sqlserver.env; set +a
   /opt/mssql-tools18/bin/sqlcmd -S "$DBENDPOINT" -U "$DBUSER" -N \
     -F "$DBCERTNAME" -d pagila -Q "SELECT @@VERSION"
   ```

## Troubleshooting

| Symptom | Fix |
|---|---|
| `validate.sh` keeps waiting | The VM is still booting; the PHP drivers build from source. SSH in as above, then `sudo tail -f /var/log/adminer-setup.log`. |
| `pagila` is missing or empty | Look for `WARN` in `/var/log/adminer-setup.log`, then read that step's `/tmp/<script>.log`. |
| `sqlcmd`: subject name does not match host name | Pass `-F "$DBCERTNAME"`: the certificate doesn't carry the private DNS name. |
| Adminer can't reach the server | `getent hosts sqlserver.internal.sqlserver-zone.local` on the VM should return the instance's private IP. |
| Sign-in fails | The user is `sqlserver`, Cloud SQL's built-in admin, not `sqladmin`. |
| `check_env.sh` refuses to run | Resources with this lab's names exist outside this state: a previous build wasn't destroyed. |

## Teardown

```bash
./destroy.sh
```

Takes about **5 minutes**. The database goes with its backups; there is no
final backup. The script then asks Google Cloud whether anything is left:
the Cloud SQL instance, the VM and its disk, the secret, the DNS zone, the
firewall rules, the reserved range and the VPC.

## Notes

- **Lab only.** Adminer is served over plain HTTP to the internet, and the
  database password is in the VM's startup script metadata. Restrict
  `sqlserver-allow-http` to your IP and add TLS for anything more.
