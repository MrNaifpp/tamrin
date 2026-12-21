-- Paste in production's SQL editor after docs/go-live-1.10-prod-bundle.sql.
-- Every row should say ok = true.

select 'migrations recorded (19)' as item,
       count(*)::text as value,
       count(*) = 19 as ok
from supabase_migrations.schema_migrations
where version in ('20260901100000','20260914100000','20261009100000','20261009110000',
                  '20261016100000','20261017100000','20261109100000','20261203100000',
                  '20261209100000','20261209100500','20261209110000','20261215100000',
                  '20261216100000','20261216110000','20261216120000','20261217100000',
                  '20261219100000','20261219110000','20261221100000')
union all
select 'new tables (6)',
       count(*)::text,
       count(*) = 6
from unnest(array['public.match_award_polls','public.workspace_join_requests',
                  'public.match_award_boosts','public.player_portrait_jobs',
                  'public.lineup_thoughts','public.volleyball_ratings']) t
where to_regclass(t) is not null
union all
select 'new cron jobs (3)',
       count(*)::text,
       count(*) = 3
from cron.job
where jobname in ('match-award-notifications','match-award-rerate','rating-reminders')
union all
select 'storage buckets (2)',
       count(*)::text,
       count(*) = 2
from storage.buckets
where id in ('player-portraits-private','player-cards')
union all
select 'debt rule still held (stand-in)',
       case when position('unpaid' in prosrc) > 0 then 'real rule' else 'stand-in' end,
       position('event_participants' in prosrc) = 0
from pg_proc
where proname = 'unpaid_debt_event' and pronamespace = 'public'::regnamespace;
