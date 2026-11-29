CREATE TABLE IF NOT EXISTS requests (
  request_id text PRIMARY KEY,
  payload jsonb NOT NULL,
  state text NOT NULL CHECK (state IN ('working','retry','confirmed','conflict')),
  step text NOT NULL,
  owner_id text NOT NULL,
  lease_until timestamptz NOT NULL,
  contact_id text, deal_id text, last_error text,
  manager_email text NOT NULL DEFAULT 'Not sent',
  client_email text NOT NULL DEFAULT 'Not sent',
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS events (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  request_id text NOT NULL REFERENCES requests, execution_id text NOT NULL,
  event text NOT NULL, recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE OR REPLACE FUNCTION claim_request(input jsonb, worker text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE
  key text := input->>'request_id';
  original jsonb := input - 'request_id';
  row_data requests%ROWTYPE;
  outcome text;
BEGIN
  INSERT INTO requests(request_id,payload,state,step,owner_id,lease_until)
  VALUES(key,original,'working','registered',worker,now()+interval '5 minutes')
  ON CONFLICT DO NOTHING;
  SELECT * INTO STRICT row_data FROM requests WHERE request_id=key FOR UPDATE;
  IF row_data.payload <> original THEN
    UPDATE requests SET state='conflict',last_error='Different details for this request number',updated_at=now() WHERE request_id=key;
    outcome := 'conflict';
  ELSIF row_data.state IN ('confirmed','conflict') THEN outcome := row_data.state;
  ELSIF row_data.owner_id=worker OR row_data.state='retry' OR row_data.lease_until<=now() THEN
    UPDATE requests SET owner_id=worker,state='working',lease_until=now()+interval '5 minutes',updated_at=now() WHERE request_id=key;
    outcome := 'process';
  ELSE outcome := 'pending';
  END IF;
  INSERT INTO events(request_id,execution_id,event) VALUES(key,worker,outcome);
  RETURN jsonb_build_object('route',outcome,'request_id',key,'payload',row_data.payload,'worker',worker);
END $$;

CREATE OR REPLACE FUNCTION checkpoint(key text,worker text,next_step text,contact text,deal text,problem text)
RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE r requests%ROWTYPE;
BEGIN
  SELECT * INTO STRICT r FROM requests WHERE request_id=key FOR UPDATE;
  IF r.state='working' AND r.owner_id=worker THEN
    UPDATE requests SET step=next_step,contact_id=coalesce(contact,contact_id),deal_id=coalesce(deal,deal_id),
      state=CASE WHEN problem IS NOT NULL THEN 'retry' WHEN next_step='association verified' THEN 'confirmed' ELSE 'working' END,
      last_error=problem,updated_at=now(),lease_until=now()+interval '5 minutes'
      WHERE request_id=key RETURNING * INTO r;
    INSERT INTO events(request_id,execution_id,event) VALUES(key,worker,next_step);
  END IF;
  RETURN jsonb_build_object('request_id',key,'state',r.state,'owned',r.owner_id=worker,'contact_id',r.contact_id,'deal_id',r.deal_id);
END $$;
