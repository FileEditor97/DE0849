#!/bin/bash
# Scenario B - create or replace the test subscriber (safe to re-run). Run by the `provision` service.
set -euo pipefail

js="
const n = v => NumberInt(v);
const ambr = () => ({ downlink: { value: n(1), unit: n(3) }, uplink: { value: n(1), unit: n(3) } });
db.subscribers.replaceOne({ imsi: '$UE_IMSI' }, {
  schema_version: n(1), imsi: '$UE_IMSI', msisdn: [], imeisv: [], mme_host: [], mm_realm: [], purge_flag: [],
  slice: [ { _id: new ObjectId(), sst: n(1), default_indicator: true, session: [ {
    _id: new ObjectId(), name: 'internet', type: n(1),
    qos: { index: n(9), arp: { priority_level: n(8), pre_emption_capability: n(1), pre_emption_vulnerability: n(1) } },
    ambr: ambr(), pcc_rule: [] } ] } ],
  security: { k: '$UE_KEY', op: null, opc: '$UE_OPC', amf: '8000' },
  ambr: ambr(),
  access_restriction_data: 32, network_access_mode: 0, subscriber_status: 0,
  operator_determined_barring: 0, subscribed_rau_tau_timer: 12, __v: 0
}, { upsert: true });
print('subscribers: ' + db.subscribers.countDocuments({}));
"
command -v mongosh >/dev/null && S=mongosh || S=mongo
exec "$S" --quiet mongodb://10.20.4.20/open5gs --eval "$js"
