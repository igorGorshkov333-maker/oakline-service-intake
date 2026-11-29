# Oakline repair requests

A homeowner asks for a porch repair. The office gets an email with the budget, callback number and a link to the HubSpot deal. The homeowner gets a confirmation with a request number.

Oakline Home Services is a fictional repair business. The demo uses n8n Forms, HubSpot, a PostgreSQL intake journal and a local Mailpit inbox. All customer records used for testing were synthetic.

```mermaid
flowchart LR
    F[Repair request] --> J[(Intake journal)]
    J --> C[Find or create contact]
    C --> D[Open or recover deal]
    D --> M[Email the office]
    M --> H[Confirm with homeowner]
```

## From request to callback

1. The homeowner selects a service, describes the job and gives a budget and contact details.
2. n8n checks the form, saves the request and finds or creates the contact by email. A unique request number ties the submission to one deal.
3. After verifying the link between contact and deal, n8n sends the office notification and customer confirmation. Each recipient has a separate delivery status.

## What happens when something goes wrong?

| Case tested on the demo stand | Result |
| --- | --- |
| Two simultaneous submissions from the same form | One deal and one email per recipient. |
| A fresh form from the same person with identical details | A second deal on the existing contact. |
| Invalid email or empty description | The form asked for a correction. Neither case created a deal or sent mail. |
| HubSpot refused a write | The journal retained the request for an operator to retry. |
| HubSpot saved the deal and its reply was lost | Recovery found the original deal by request number. |
| SMTP rejected the customer email | The operator retried the missing message. The office received one copy. |
| SMTP accepted the message and the connection dropped | The operator matched the captured message before updating its status. No second copy was sent. |

The acceptance run produced one contact, six deals and twelve new messages in Mailpit. Mailpit captures mail locally. Delivery to an external mailbox requires a separate test with the intended provider.

[Run the demo and connect a HubSpot test account](SETUP.md)
