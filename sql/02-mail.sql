BEGIN;
ALTER TABLE requests ADD COLUMN IF NOT EXISTS mail_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE requests ALTER COLUMN mail_enabled SET DEFAULT true;
ALTER TABLE requests ALTER COLUMN manager_email SET DEFAULT 'Pending';
ALTER TABLE requests ALTER COLUMN client_email SET DEFAULT 'Pending';
ALTER TABLE requests ADD COLUMN IF NOT EXISTS mail_owner text;
ALTER TABLE requests ADD COLUMN IF NOT EXISTS mail_lease timestamptz;
ALTER TABLE requests ADD COLUMN IF NOT EXISTS mail_dirty boolean NOT NULL DEFAULT false;
ALTER TABLE requests ADD COLUMN IF NOT EXISTS mail_issue text;

CREATE OR REPLACE FUNCTION oak_mail(a jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  k text := a->>'key'; w text := a->>'worker'; cmd text := a->>'cmd';
  recipient text := a->>'recipient'; new_status text := a->>'status';
  route text := 'stop'; manual boolean := coalesce((a->>'manual')::boolean,false);
  r requests%ROWTYPE; old_status text;
BEGIN
  IF cmd='claim' AND k IS NULL AND manual THEN
    SELECT request_id INTO k FROM requests WHERE mail_enabled AND state='confirmed'
    AND (mail_owner IS NULL OR mail_lease < now())
    AND (mail_dirty OR (manager_email IN ('Pending','Rejected') OR
        (manager_email='SMTP accepted' AND client_email IN ('Pending','Rejected'))))
    ORDER BY updated_at LIMIT 1 FOR UPDATE SKIP LOCKED;
  END IF;
  SELECT * INTO r FROM requests WHERE request_id=k FOR UPDATE;
  IF NOT FOUND OR NOT r.mail_enabled THEN RETURN jsonb_build_object('route','stop'); END IF;
  IF cmd='claim' AND r.state='confirmed' AND (r.mail_owner IS NULL OR r.mail_lease < now()) THEN
    UPDATE requests SET mail_owner=w,mail_lease=now()+interval '10 minutes' WHERE request_id=k;
    route := 'claimed';
  ELSIF r.mail_owner=w THEN
    IF cmd='reserve' AND r.state='confirmed' THEN
      recipient := CASE WHEN r.manager_email<>'SMTP accepted' THEN 'manager' ELSE 'client' END;
      old_status := CASE WHEN recipient='manager' THEN r.manager_email ELSE r.client_email END;
      IF old_status='Pending' OR (old_status='Rejected' AND manual) THEN
        new_status := 'Unknown'; route := 'send';
      ELSE route := 'sync'; END IF;
    ELSIF cmd='result' AND recipient IN ('manager','client') AND new_status IN ('SMTP accepted','Rejected','Unknown') THEN
      old_status := CASE WHEN recipient='manager' THEN r.manager_email ELSE r.client_email END;
      IF old_status='Unknown' THEN route := 'sync'; END IF;
    ELSIF cmd='mirrored' THEN
      IF r.state='confirmed' AND r.manager_email='SMTP accepted' AND r.client_email='Pending' THEN
        route := 'next';
      END IF;
      UPDATE requests SET mail_dirty=false,
        mail_owner=CASE WHEN route='next' THEN w END,mail_lease=CASE WHEN route='next' THEN now()+interval '10 minutes' END
        WHERE request_id=k;
    ELSIF cmd='mirror_failed' THEN
      UPDATE requests SET mail_dirty=true,mail_owner=NULL,mail_lease=NULL,updated_at=now() WHERE request_id=k;
    END IF;
    IF route='send' OR (cmd='result' AND route='sync') THEN
      UPDATE requests SET manager_email=CASE WHEN recipient='manager' THEN new_status ELSE manager_email END,
        client_email=CASE WHEN recipient='client' THEN new_status ELSE client_email END,mail_dirty=true,
        mail_issue=CASE WHEN cmd='reserve' THEN 'Check receipt before retrying an interrupted SMTP transaction'
          WHEN new_status<>'SMTP accepted' THEN left(a->>'detail',450) END,
        updated_at=now(),mail_lease=now()+interval '10 minutes' WHERE request_id=k;
      INSERT INTO events(request_id,execution_id,event) VALUES(k,w,recipient||' '||new_status||' · '||
        CASE WHEN cmd='reserve' THEN 'before SMTP' ELSE left(coalesce(a->>'detail',''),300) END);
    END IF;
  END IF;
  SELECT * INTO r FROM requests WHERE request_id=k;
  RETURN jsonb_build_object('route',route,'request_id',k,'deal_id',r.deal_id,'payload',r.payload,
    'manager',r.manager_email,'client',r.client_email,'recipient',recipient,'issue',r.mail_issue);
END $$;
COMMIT;
