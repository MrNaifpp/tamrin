-- Paste in the SQL editor after docs/go-live-2026-12-31-prod-bundle.sql, in the
-- sandbox and in production alike.
-- Every row should say ok = true.

select 'migrations recorded (7)' as item,
       count(*)::text as value,
       count(*) = 7 as ok
from supabase_migrations.schema_migrations
where version in ('20261231100000','20261231110000','20261231120000','20261231130000','20261231140000','20261231150000',
                  '20270101100000')
union all
select 'jobs behind the removed pushes (0)',
       count(*)::text,
       count(*) = 0
from cron.job
where jobname in ('match-award-rerate','rating-reminders','event-reminders-am','event-reminders-pm')
   or command ~ '(rerate|enqueue_rating_reminders|enqueue_event_reminders)'
union all
select 'the award''s own job still runs (1)',
       count(*)::text,
       count(*) = 1
from cron.job
where jobname = 'match-award-notifications'
union all
select 'functions behind the removed pushes (0)',
       count(*)::text,
       count(*) = 0
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('enqueue_match_award_rerate_pushes','is_ratable_in_workspace','announce_seat_reopened',
                  'enqueue_event_reminders','enqueue_rating_reminders','announce_rating_momentum','rating_push_event_id')
union all
select 'functions that can still queue one (0)',
       count(*)::text,
       count(*) = 0
from pg_proc
where pronamespace = 'public'::regnamespace
  and prosrc ~ '(seat_reopened|seat_refilled|seat_available|match_award_rerate|event_reminder''|rating_momentum|rating_reminder)'
union all
select 'triggers and tables behind the rating pushes (0)',
       (select count(*) from pg_trigger where tgname = 'trg_announce_rating_momentum')::text
         || ' + ' || (select count(*) from pg_class
                      where relnamespace = 'public'::regnamespace
                        and relname in ('rating_momentum_marks','rating_reminder_marks'))::text,
       not exists (select 1 from pg_trigger where tgname = 'trg_announce_rating_momentum')
         and to_regclass('public.rating_momentum_marks') is null
         and to_regclass('public.rating_reminder_marks') is null
union all
select 'whoever registered hears only that it is full',
       case when position('not mine.seated and not mine.asked' in prosrc) > 0 then 'yes' else 'no' end,
       position('not mine.seated and not mine.asked' in prosrc) > 0
         and position('jsonb_build_object(''seated'', true)' in prosrc) > 0
from pg_proc
where proname = 'announce_event_fill' and pronamespace = 'public'::regnamespace
union all
select 'both payment reminders ask only who owes (2)',
       count(*)::text,
       count(*) = 2
from pg_proc
where pronamespace = 'public'::regnamespace
  and proname in ('remind_event_members','remind_participant_payment')
  and position('event_unpaid_payers' in prosrc) > 0
union all
select 'who owes is not readable from the app',
       case when count(*) = 1 then 'yes' else 'no' end,
       count(*) = 1 and not bool_or(has_function_privilege('authenticated', oid, 'execute')
                                    or has_function_privilege('anon', oid, 'execute'))
from pg_proc
where proname = 'event_unpaid_payers' and pronamespace = 'public'::regnamespace
union all
select 'the organizer still hears of a withdrawal',
       case when position('member_declined' in prosrc) > 0 then 'yes' else 'no' end,
       position('member_declined' in prosrc) > 0
from pg_proc
where proname = 'decline_event' and pronamespace = 'public'::regnamespace
union all
select 'the award reads his own card',
       case when position('coalesce(u.player_card_url, c.portrait_url)' in prosrc) > 0 then 'yes' else 'no' end,
       position('coalesce(u.player_card_url, c.portrait_url)' in prosrc) > 0
         and position('winnerAwardImageURL' in prosrc) = 0
from pg_proc
where proname = 'get_match_award' and pronamespace = 'public'::regnamespace
union all
select 'the member list carries player cards',
       case when position('player_card_url' in prosrc) > 0 then 'yes' else 'no' end,
       position('player_card_url' in prosrc) > 0
from pg_proc
where proname = 'get_workspace' and pronamespace = 'public'::regnamespace
union all
select 'one way to name the three, and it can wait (1)',
       count(*)::text,
       count(*) = 1 and bool_and('p_wait' = any(proargnames))
from pg_proc
where proname = 'nominate_match_award' and pronamespace = 'public'::regnamespace
union all
select 'the app can ask what a nominee is missing',
       case when count(*) = 1 then 'yes' else 'no' end,
       count(*) = 1 and bool_and(has_function_privilege('authenticated', oid, 'execute'))
from pg_proc
where proname = 'my_match_award_todo' and pronamespace = 'public'::regnamespace
union all
select 'a nominee who saves can open the vote',
       case when count(*) = 1 then 'yes' else 'no' end,
       count(*) = 1
from pg_trigger
where tgname = 'users_match_award_nominee_saved' and tgrelid = 'public.users'::regclass and tgenabled <> 'D'
union all
select 'the minute job lets a waiting vote out',
       case when position('advance_held_match_award' in prosrc) > 0 then 'yes' else 'no' end,
       position('advance_held_match_award' in prosrc) > 0
from pg_proc
where proname = 'enqueue_match_award_notifications' and pronamespace = 'public'::regnamespace
union all
select 'the two waits, 15 minutes then 5 (2)',
       count(*)::text,
       count(*) = 2
from pg_proc
where pronamespace = 'public'::regnamespace
  and ((proname = 'match_award_nominee_time' and prosrc ~ '''15 minutes''')
    or (proname = 'match_award_last_call' and prosrc ~ '''5 minutes'''))
union all
select 'columns the waiting vote needs (3)',
       count(*)::text,
       count(*) = 3
from information_schema.columns
where table_schema = 'public'
  and ((table_name = 'match_award_polls' and column_name in ('nominated_at','owner_alerted_at'))
    or (table_name = 'push_outbox' and column_name = 'details'))
union all
select 'a push about a person says who he is',
       case when count(*) = 1 then 'yes' else 'no' end,
       count(*) = 1 and not bool_or(has_function_privilege('authenticated', tgfoid, 'execute'))
from pg_trigger
where tgname = 'trg_name_who_is_behind_push' and tgrelid = 'public.push_outbox'::regclass and tgenabled <> 'D'
union all
-- The rule is read back out of the table and tried on four values, since two
-- rules on one column would both have to agree.
select 'a cheer takes any emoji, and only an emoji',
       count(*)::text || ' rule',
       count(*) = 1
         and bool_and('🍕' ~ rule and '❤️‍🔥' ~ rule and 'كفو' !~ rule and '🔥🔥' !~ rule)
from (
  select substring(pg_get_expr(conbin, conrelid) from $re$~ '([^']+)'::text$re$) as rule
  from pg_constraint
  where conrelid = 'public.match_award_cheers'::regclass
    and contype = 'c'
    and conkey = array[(select attnum from pg_attribute
                        where attrelid = 'public.match_award_cheers'::regclass and attname = 'emoji')]
) rules;
