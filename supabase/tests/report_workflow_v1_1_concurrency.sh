#!/usr/bin/env bash
set -euo pipefail

: "${DATABASE_URL:?DATABASE_URL is required}"
OPERATOR="11111111-1111-4111-8111-111111111111"
PROCESSOR="22222222-2222-4222-8222-222222222222"
REPORT_ASSIGN="bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
REPORT_APPROVE="cccccccc-cccc-4ccc-8ccc-cccccccccccc"

psql "$DATABASE_URL" -v ON_ERROR_STOP=1 <<SQL
insert into public.reports(id,report_code,category,description,location_text,lookup_secret_hash)
values ('$REPORT_APPROVE','NXS-CCCC000003','Khác',
        'Hồ sơ kiểm thử cạnh tranh phê duyệt đủ độ dài nội dung.',
        'Khu vực kiểm thử C',repeat('c',64));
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

echo "workflow V1.1 concurrency tests passed"
