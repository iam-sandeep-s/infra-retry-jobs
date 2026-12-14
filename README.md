# infra-retry-jobs

Scheduled GitHub Actions jobs that retry infrastructure provisioning until it succeeds.

## How it works

- `.github/workflows/oci-a1-retry.yml` runs every 5 minutes and can also be started manually.
- `scripts/oci-a1-launch.sh` uses the OCI CLI to launch the instance, retrying a few times per run.
- Capacity and rate-limit errors are retried. Auth and other errors fail the run.
- On success, or if the instance already exists, the workflow disables itself and sends a notification.

## Setup

1. Create a dedicated cloud user with an API key and a policy limited to managing compute instances and using the target network.
2. Add the following repository secrets (Settings → Secrets and variables → Actions):

   | Secret | Description |
   |---|---|
   | `OCI_USER_OCID` | API user OCID |
   | `OCI_TENANCY_OCID` | Tenancy OCID |
   | `OCI_FINGERPRINT` | API key fingerprint |
   | `OCI_PRIVATE_KEY` | API private key (PEM contents) |
   | `OCI_COMPARTMENT_OCID` | Compartment to create the instance in |
   | `OCI_AD_NAME` | Availability domain name |
   | `OCI_SUBNET_OCID` | Subnet for the instance |
   | `OCI_IMAGE_OCID` | Image to boot from |
   | `SSH_PUBLIC_KEY` | Public key injected into the instance |
   | `TG_BOT_TOKEN` | Telegram bot token (optional) |
   | `TG_CHAT_ID` | Telegram chat ID (optional) |

3. Run the workflow once from the Actions tab to verify authentication.

## Configuration

Optional repository variables (Settings → Secrets and variables → Actions → Variables). Unset or empty values use the defaults:

| Variable | Default |
|---|---|
| `INSTANCE_NAME` | `oci-a1-instance` |
| `OCPUS` | `2` |
| `MEMORY_GB` | `12` |
| `BOOT_GB` | `50` |
| `ATTEMPTS` | `3` |
| `INTERVAL` | `90` (seconds between attempts, doubled after a 429) |

## Notes

- Scheduled runs can be delayed or skipped by GitHub.
- Scheduled workflows are disabled after 60 days without repository activity.
- Never commit keys, state files or OCIDs. All sensitive values belong in repository secrets.
