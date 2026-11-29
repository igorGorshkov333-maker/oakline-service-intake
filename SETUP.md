# Run the demo locally

Use Docker Compose and a dedicated HubSpot test account. The two web interfaces bind to localhost. Mailpit keeps all outgoing mail on the demo machine.

## Prepare HubSpot

Create a pipeline for service requests. Record the numeric portal ID, the internal pipeline ID and the internal ID for the first deal stage. The demo board used New request, Callback scheduled and Estimate sent.

Add these single-line text properties to deals. Use the exact internal names. Turn on **Require unique values** when creating `oakline_request_id`.

- `oakline_request_id`
- `oakline_phone`
- `oakline_service`
- `oakline_budget`
- `oakline_manager_email_status`
- `oakline_client_email_status`

Create a private app in the test account with read and write access to contacts and deals. Keep the token in n8n's credential store. Creating the pipeline and properties through the HubSpot UI requires separate setup permissions.

## Start the services

From the repository root, create a local journal password on first setup. Keep the .env file for later restarts.

```sh
test -f .env || (umask 077 && printf 'JOURNAL_PASSWORD=%s\n' "$(openssl rand -hex 24)" > .env)
docker compose up -d
```

PostgreSQL loads the two numbered SQL files on first start with an empty journal volume. Open [n8n](http://localhost:15678), create the local owner account, then import the workflows into this fresh instance:

```sh
docker compose exec n8n n8n import:workflow --separate --input=/imports
docker compose restart n8n
```

Refresh n8n. Configure these credentials and select the matching credential in every PostgreSQL, HTTP Request and Send Email node:

| Credential | Settings |
| --- | --- |
| PostgreSQL | Host `journal`, port 5432, database `oakline`, user `intake`, password from .env, SSL off for this local network. |
| Bearer Auth | The test account's private app token. All HubSpot HTTP nodes use this credential. |
| SMTP | Host `mailpit`, port 1025, SSL/TLS off, no username or password. Disable STARTTLS if offered. |

In **Create deal by request number**, replace `YOUR_PIPELINE_ID` and `YOUR_STAGE_ID` in the JSON body with the internal IDs. In **Prepare service email**, set `YOUR_PORTAL_ID` so the office email opens the correct deal. If your portal uses a regional HubSpot hostname, update the link builder and its hostname check together.

In **Start service emails** and **Process outstanding email**, select the imported email delivery workflow. Save the workflows, publish the email subworkflow and publish the public intake workflow. Open [the repair form](http://localhost:15678/form/oakline-repair-request).

## Check one request

Enter Dana Miller, dana.miller@example.com and (202) 555-0147. Choose Deck & porch repair, describe a loose porch step and select a budget. Submit once. Open the deal in HubSpot and check its associated contact, phone, budget and description. Open [Mailpit](http://localhost:18025) and check both messages, the office deal link and the matching request numbers.

A freshly opened form generates a new number. To test a duplicate, replay the same form submission with its original hidden request number. Opening the form again tests a new job.

## Recover a saved request

Open the journal workflow to inspect recent requests. In the intake workflow, run **Recover oldest unfinished request** to resume a failed CRM write. A worker lease can keep a recently interrupted request busy for five minutes.

Run the manual email recovery workflow to retry an explicit rejection or update pending deal statuses. An unknown SMTP outcome needs a receipt check first. From the repository root, run the following command with the number shown in the journal and the affected role (manager or client):

```sh
python3 reconcile-mail.py REQUEST_NUMBER client
```

The helper checks the sender, recipient, subject and request number against Mailpit. A single matching receipt lets it mark that delivery as accepted. Run the email recovery workflow to sync HubSpot. If the receipt is inconclusive, inspect the mailbox before deciding whether to resend.

Stop the local services with `docker compose stop`. Keep the named volumes to retain credentials, requests and captured mail.
