#!/usr/bin/env bash
set -euo pipefail

: "${DATABASE_URL:?DATABASE_URL is required}"
OPERATOR="11111111-1111-4111-8111-111111111111"
PROCESSOR="22222222-2222-4222-8222-222222222222"
REPORT_ASSIGN="12121212-1212-4121-8121-121212121212"
REPORT_APPROVE="13131313-1313-4131-8131-131313131313"
REPORT_TRANSFER="14141414-1414-4141-8141-141414141414"
REPORT_OUTCOME="15151515-1515-4151-8151-151515151515"
COORDINATOR="33333333-3333-4333-8333-333333333333"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<SQL
insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('$REPORT_ASSIGN','NXS-1212121212','Khác',
        'Hồ sơ kiểm thử cạnh tranh phân công độc lập.',
        'Khu vực kiểm thử F',repeat('f',64));
insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('$REPORT_APPROVE','NXS-1313131313','Khác',
        'Hồ sơ kiểm thử cạnh tranh phê duyệt đủ độ dài nội dung.',
        'Khu vực kiểm thử C',repeat('c',64));
insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('$REPORT_TRANSFER','NXS-1414141414','Khác',
        'Hồ sơ kiểm thử cạnh tranh chuyển cơ quan đủ độ dài nội dung.',
        'Khu vực kiểm thử E',repeat('e',64));
insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('$REPORT_OUTCOME','NXS-1515151515','Khác',
        'Hồ sơ kiểm thử hai kết quả gửi đồng thời đủ độ dài nội dung.',
        'Khu vực kiểm thử F',repeat('f',64));
SQL

# Two concurrent assignments must serialize on the report row and leave one active primary assignment.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_assign_report('$REPORT_ASSIGN','$PROCESSOR','parallel assignment A');" >/tmp/nx-assign-a.log 2>&1 &
pid_a=$!
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_assign_report('$REPORT_ASSIGN','$PROCESSOR','parallel assignment B');" >/tmp/nx-assign-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
wait "$pid_b"

active_assignments="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select count(*) from public.report_assignments where report_id='$REPORT_ASSIGN' and is_active and is_primary")"
if [[ "$active_assignments" != "1" ]]; then
  echo "CONC-01 failed: expected one active primary assignment, got $active_assignments"
  cat /tmp/nx-assign-a.log /tmp/nx-assign-b.log
  exit 1
fi

# Prepare a separate report at awaiting_closure, then race two approvals.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_assign_report('$REPORT_APPROVE','$PROCESSOR','prepare concurrent approval');"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$PROCESSOR',false); select public.workflow_submit_outcome('$REPORT_APPROVE','Kết quả xử lý dùng cho kiểm thử đồng thời phê duyệt.',null);"
outcome_id="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select id from public.report_outcomes where report_id='$REPORT_APPROVE' order by created_at desc,id desc limit 1")"
review_id="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_review_outcome('$REPORT_APPROVE','$outcome_id','approved','review for concurrent approval')" | tail -n 1 | tr -d '[:space:]')"
if [[ ! "$review_id" =~ ^[0-9a-fA-F-]{36}$ ]]; then
  echo "Could not capture review id: $review_id"
  exit 1
fi

set +e
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_approve_closure('$REPORT_APPROVE','$review_id','parallel approval A');" >/tmp/nx-approve-a.log 2>&1 &
pid_c=$!
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_approve_closure('$REPORT_APPROVE','$review_id','parallel approval B');" >/tmp/nx-approve-b.log 2>&1 &
pid_d=$!
wait "$pid_c"; result_c=$?
wait "$pid_d"; result_d=$?
set -e

successes=0
[[ "$result_c" -eq 0 ]] && successes=$((successes + 1))
[[ "$result_d" -eq 0 ]] && successes=$((successes + 1))
if [[ "$successes" -ne 1 ]]; then
  echo "CONC-02 failed: expected exactly one successful approval, got $successes"
  cat /tmp/nx-approve-a.log /tmp/nx-approve-b.log
  exit 1
fi

closure_count="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select count(*) from public.report_closures where report_id='$REPORT_APPROVE'")"
if [[ "$closure_count" != "1" ]]; then
  echo "CONC-02 failed: expected one closure row, got $closure_count"
  exit 1
fi

# Two simultaneous dispatch attempts must serialize; exactly one can move draft -> sent.
transfer_id="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_create_transfer('$REPORT_TRANSFER','$COORDINATOR','Cơ quan kiểm thử','REF-CI',now() + interval '1 day');" | tail -n 1 | tr -d '[:space:]')"
if [[ ! "$transfer_id" =~ ^[0-9a-fA-F-]{36}$ ]]; then
  echo "Could not capture transfer id: $transfer_id"
  exit 1
fi

draft_state="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select t.status || ':' || r.workflow_status from public.report_transfers t join public.reports r on r.id=t.report_id where t.id='$transfer_id'")"
if [[ "$draft_state" != "draft:new" ]]; then
  echo "STATE-TRANSFER-00 failed: a draft transfer must not mark the case as awaiting agency: $draft_state"
  exit 1
fi

set +e
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$COORDINATOR',false); select public.workflow_update_transfer('$transfer_id','sent',null);" >/tmp/nx-transfer-a.log 2>&1 &
pid_e=$!
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$COORDINATOR',false); select public.workflow_update_transfer('$transfer_id','sent',null);" >/tmp/nx-transfer-b.log 2>&1 &
pid_f=$!
wait "$pid_e"; result_e=$?
wait "$pid_f"; result_f=$?
set -e

transfer_successes=0
[[ "$result_e" -eq 0 ]] && transfer_successes=$((transfer_successes + 1))
[[ "$result_f" -eq 0 ]] && transfer_successes=$((transfer_successes + 1))
if [[ "$transfer_successes" -ne 1 ]]; then
  echo "CONC-03 failed: expected exactly one successful dispatch, got $transfer_successes"
  cat /tmp/nx-transfer-a.log /tmp/nx-transfer-b.log
  exit 1
fi

transfer_state="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select t.status || ':' || r.workflow_status from public.report_transfers t join public.reports r on r.id=t.report_id where t.id='$transfer_id'")"
if [[ "$transfer_state" != "sent:awaiting_agency" ]]; then
  echo "CONC-03 failed: dispatch and report states diverged: $transfer_state"
  exit 1
fi

# Cancellation after dispatch returns the case to active processing, not awaiting agency.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$COORDINATOR',false); select public.workflow_update_transfer('$transfer_id','cancelled','');"
transfer_state="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select t.status || ':' || r.workflow_status from public.report_transfers t join public.reports r on r.id=t.report_id where t.id='$transfer_id'")"
if [[ "$transfer_state" != "cancelled:new" ]]; then
  echo "STATE-TRANSFER-01 failed: cancellation did not restore the pre-transfer state: $transfer_state"
  exit 1
fi

# CONC-03: two simultaneous outcomes on the same report serialize; only one is accepted.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$OPERATOR',false); select public.workflow_assign_report('$REPORT_OUTCOME','$PROCESSOR','prepare concurrent outcomes');"
set +e
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$PROCESSOR',false); select public.workflow_submit_outcome('$REPORT_OUTCOME','Concurrent outcome A is sufficiently detailed.',null);" >/tmp/nx-outcome-a.log 2>&1 &
pid_g=$!
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -c "set role authenticated; select set_config('request.jwt.claim.sub','$PROCESSOR',false); select public.workflow_submit_outcome('$REPORT_OUTCOME','Concurrent outcome B is sufficiently detailed.',null);" >/tmp/nx-outcome-b.log 2>&1 &
pid_h=$!
wait "$pid_g"; result_g=$?
wait "$pid_h"; result_h=$?
set -e

outcome_successes=0
[[ "$result_g" -eq 0 ]] && outcome_successes=$((outcome_successes + 1))
[[ "$result_h" -eq 0 ]] && outcome_successes=$((outcome_successes + 1))
if [[ "$outcome_successes" -ne 1 ]]; then
  echo "CONC-03 failed: expected exactly one accepted outcome, got $outcome_successes"
  cat /tmp/nx-outcome-a.log /tmp/nx-outcome-b.log
  exit 1
fi
outcome_state="$(psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -tAc "select r.workflow_status || ':' || count(o.id)::text from public.reports r left join public.report_outcomes o on o.report_id=r.id where r.id='$REPORT_OUTCOME' group by r.workflow_status")"
if [[ "$outcome_state" != "awaiting_review:1" ]]; then
  echo "CONC-03 failed: outcome count/state inconsistent: $outcome_state"
  exit 1
fi

echo "workflow V1.1 concurrency tests passed"
