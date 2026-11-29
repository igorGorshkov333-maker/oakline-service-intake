"""Reconcile one uncertain Oakline SMTP result against a captured Mailpit message."""
import argparse
import json
import re
import subprocess
from html.parser import HTMLParser
from urllib.parse import quote, urlencode
from urllib.request import urlopen


def query(sql, **params):
    args = ["docker", "compose", "exec", "-T", "journal", "psql",
            "-XAtq", "-v", "ON_ERROR_STOP=1", "-U", "intake", "-d", "oakline"]
    for name, value in params.items():
        args.extend(["-v", f"{name}={value}"])
    return subprocess.run(args, input=sql, text=True, capture_output=True,
                          check=True).stdout.strip()


def mailpit(path):
    with urlopen("http://127.0.0.1:18025/api/v1/" + path, timeout=10) as response:
        return json.load(response)


class VisibleText(HTMLParser):
    def __init__(self):
        super().__init__()
        self.parts = []

    def handle_data(self, data):
        if data.strip():
            self.parts.append(data.strip())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("key")
    parser.add_argument("role", choices=["manager", "client"])
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9]{10,16}-[0-9]{1,9}-[0-9]{1,9}", args.key):
        parser.error("Use a request number from the intake journal.")
    column = args.role + "_email"
    row = query(f"""SELECT json_build_object('email',payload->>'email','status',{column},
        'service',payload->>'service_type','name',payload->>'full_name') FROM requests
        WHERE request_id=:'key' AND mail_enabled AND state='confirmed';""", key=args.key)
    if not row:
        raise SystemExit("No confirmed request with that reference.")
    request = json.loads(row)
    manager = args.role == "manager"
    address = "office@oakline.example" if manager else request["email"]
    label = {"Deck & porch repair": "deck repair", "Door & trim repair": "door and trim repair",
             "Plumbing repair": "plumbing repair"}[request["service"]]
    subject = (f"New {label} request — {request['name']}" if manager
               else f"Oakline received your {label} request")
    data = mailpit("search?" + urlencode({"query": f"to:{address} {args.key}", "limit": 100}))
    matches = []
    for summary in data["messages"]:
        if summary["Subject"] != subject:
            continue
        msg = mailpit("message/" + quote(summary["ID"], safe=""))
        view = VisibleText()
        view.feed(msg["HTML"])
        if (msg["From"]["Address"] == "service@oakline.example"
                and [item["Address"] for item in msg["To"]] == [address]
                and ("Request ID", args.key) in zip(view.parts, view.parts[1:])):
            matches.append(summary["ID"])
    if len(matches) != 1 or len(data["messages"]) >= 100:
        raise SystemExit("Receipt is inconclusive. Keep the current status and inspect Mailpit.")
    if request["status"] == "SMTP accepted":
        print("Already confirmed:", matches[0])
        return
    receipt = query(f"""WITH changed AS (
        UPDATE requests SET {column}='SMTP accepted',mail_dirty=true,mail_owner=NULL,
        mail_lease=NULL,mail_issue=NULL,updated_at=now() WHERE request_id=:'key'
        AND state='confirmed' AND mail_enabled AND {column}='Unknown'
        AND (mail_owner IS NULL OR mail_lease<now()) RETURNING request_id)
        INSERT INTO events(request_id,execution_id,event) SELECT request_id,'receipt-review',
        :'role' || ' SMTP accepted · Mailpit ' || :'receipt' FROM changed RETURNING request_id;""",
                    key=args.key, role=args.role, receipt=matches[0])
    if not receipt:
        raise SystemExit("No idle Unknown result to reconcile. Check the operator journal.")
    print("Receipt confirmed:", matches[0], "— run Resume outstanding email to sync HubSpot.")


if __name__ == "__main__":
    main()
