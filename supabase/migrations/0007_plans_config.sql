-- ============================================================================
--  Anees — plans, products, credit costs and feature access (configuration)
-- ============================================================================
--  Every number the subscription model depends on lives in these tables:
--  how many children a plan may keep active, how many AI credits it grants,
--  what each AI operation costs, which features a plan unlocks, and the free
--  quotas. Triggers, SQL functions, the backend and the app all read them at
--  the moment they need them. Changing a row changes behaviour — no migration,
--  no backend deploy, no App Store release.
--
--  Readable by any signed-in parent (the plans screen shows them), writable by
--  no client role. The backend's service role and the SQL editor can change
--  them; see docs/subscriptions.md for how.
--
--  Prices are deliberately absent. The App Store owns them, localises them and
--  changes them; the app shows Apple's displayPrice and nothing of ours.
-- ============================================================================

-- ----------------------------------------------------------------------------
--  plan_limits — one row per plan
-- ----------------------------------------------------------------------------
--  `rank` orders the plans (an upgrade is a move to a higher rank) and matches
--  the order inside the App Store subscription group.

create table public.plan_limits (
    plan                 text        primary key check (plan ~ '^[a-z_]+$'),
    rank                 smallint    not null unique check (rank >= 0),
    display_name         text        not null check (length(btrim(display_name)) > 0),
    max_active_children  integer     not null check (max_active_children >= 1),
    -- Granted at the start of each monthly credit period, shared by the account.
    monthly_credits      integer     not null default 0 check (monthly_credits >= 0),
    -- Granted instead of monthly_credits for a period that is an introductory
    -- free trial.
    trial_credits        integer     not null default 0 check (trial_credits >= 0),
    -- How many unused credits survive into the next period. 0 = none roll over.
    rollover_max_credits integer     not null default 0 check (rollover_max_credits >= 0),
    -- Minimum days between two changes of which children are active.
    active_switch_days   integer     not null default 30 check (active_switch_days >= 0),
    updated_at           timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
--  plan_products — App Store product id → plan and billing period
-- ----------------------------------------------------------------------------

create table public.plan_products (
    product_id  text        primary key check (length(btrim(product_id)) > 0),
    plan        text        not null references public.plan_limits (plan) on update cascade,
    period      text        not null check (period in ('monthly', 'annual')),
    updated_at  timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
--  credit_costs — the catalogue of metered operations
-- ----------------------------------------------------------------------------
--  The cost is decided here and only here; a client never sends it. A cost of
--  0 keeps the operation in the catalogue (so quotas and logs can name it)
--  without charging for it.
--
--  `label` is the parent-facing wording on the credit history screen.

create table public.credit_costs (
    operation   text        primary key check (operation ~ '^[a-z_]+$'),
    cost        integer     not null check (cost >= 0),
    label       text        not null check (length(btrim(label)) > 0),
    updated_at  timestamptz not null default now()
);

-- ----------------------------------------------------------------------------
--  plan_quotas — free allowances, per plan and operation
-- ----------------------------------------------------------------------------
--  A separate table rather than columns on plan_limits so a new quota is a row,
--  not a migration. An operation with a quota row for a plan is allowed
--  `allowance` times per rolling `window_days`, counted across the whole
--  account or per child, and is never charged credits on that plan.
--
--  Rolling windows (the last 24 hours, the last 7 days) rather than calendar
--  days: no time zone to agree on between the server and a family's phone,
--  and the reset time shown to a parent is exact.

create table public.plan_quotas (
    plan         text        not null references public.plan_limits (plan)
                                 on update cascade on delete cascade,
    operation    text        not null references public.credit_costs (operation)
                                 on update cascade on delete cascade,
    scope        text        not null check (scope in ('account', 'child')),
    window_days  integer     not null check (window_days between 1 and 366),
    allowance    integer     not null check (allowance >= 0),
    updated_at   timestamptz not null default now(),
    primary key (plan, operation)
);

-- ----------------------------------------------------------------------------
--  feature_configurations — which plan unlocks which feature, and global flags
-- ----------------------------------------------------------------------------
--  A row with a plan answers "does this plan include this feature?". A row
--  with plan = null is a global setting — today only
--  `accept_local_subscriptions`, which decides whether subscription rows with
--  environment = local or xcode count for anything (see 0008). It is false
--  here and in the cloud; only supabase/seed-local sets it to true.
--
--  A missing row means "not included": a feature is off until a row turns it
--  on.

create table public.feature_configurations (
    id          bigint      generated always as identity primary key,
    feature     text        not null check (feature ~ '^[a-z_]+$'),
    plan        text        references public.plan_limits (plan)
                                on update cascade on delete cascade,
    enabled     boolean     not null,
    description text,
    updated_at  timestamptz not null default now()
);

-- One row per (feature, plan), and one global row per feature.
create unique index feature_configurations_feature_plan_key
    on public.feature_configurations (feature, coalesce(plan, ''));

-- ----------------------------------------------------------------------------
--  updated_at
-- ----------------------------------------------------------------------------

create trigger plan_limits_set_updated_at before update on public.plan_limits
    for each row execute function public.set_updated_at();
create trigger plan_products_set_updated_at before update on public.plan_products
    for each row execute function public.set_updated_at();
create trigger credit_costs_set_updated_at before update on public.credit_costs
    for each row execute function public.set_updated_at();
create trigger plan_quotas_set_updated_at before update on public.plan_quotas
    for each row execute function public.set_updated_at();
create trigger feature_configurations_set_updated_at before update on public.feature_configurations
    for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
--  Values
-- ----------------------------------------------------------------------------

insert into public.plan_limits
    (plan, rank, display_name, max_active_children, monthly_credits, trial_credits,
     rollover_max_credits, active_switch_days)
values
    ('free',   0, 'المجانية',     1,   0,   0, 0, 30),
    ('plus',   1, 'أنيس بلس',     2, 400,  80, 0, 30),
    ('family', 2, 'أنيس العائلة', 4, 800, 160, 0, 30);

insert into public.plan_products (product_id, plan, period) values
    ('com.anees.plus.monthly',   'plus',   'monthly'),
    ('com.anees.plus.annual',    'plus',   'annual'),
    ('com.anees.family.monthly', 'family', 'monthly'),
    ('com.anees.family.annual',  'family', 'annual');

insert into public.credit_costs (operation, cost, label) values
    ('story_generation',       10, 'تأليف قصة'),
    ('reading_passage',         5, 'نص قراءة جديد'),
    ('story_questions',         2, 'أسئلة الفهم'),
    ('pronunciation_analysis',  2, 'تحليل النطق'),
    ('writing_correction',      2, 'تصحيح الكتابة'),
    ('handwriting_evaluation',  3, 'تقييم الخط'),
    ('word_game_round',         0, 'جولة في لعبة الكلمات'),
    ('dashboard_summary',       0, 'ملخص لوحة التقدم');

insert into public.plan_quotas (plan, operation, scope, window_days, allowance) values
    -- رفيق القراءة: three new passages a week for the whole account.
    ('free', 'reading_passage', 'account', 7, 3),
    -- لعبة الكلمات: three rounds a day for each child.
    ('free', 'word_game_round', 'child',   1, 3);

-- Feature access. Mini-games, achievements, the library and the child's own
-- dashboard view are free for everyone and are not listed.
insert into public.feature_configurations (feature, plan, enabled, description)
select f.feature, p.plan,
       case when p.plan = 'free' then f.free_enabled else true end,
       f.description
from (values
    ('reading_companion',    true,  'رفيق القراءة'),
    ('word_game',            true,  'لعبة الكلمات'),
    ('pronunciation',        false, 'تحسين النطق'),
    ('writing_correction',   false, 'تصحيح الكتابة'),
    ('handwriting',          false, 'تقييم الخط'),
    ('story_creation',       false, 'اصنع قصتك'),
    ('dashboard_ai_summary', false, 'الملخص الذكي في لوحة التقدم'),
    ('dashboard_advanced',   false, 'الأخطاء المتكررة والتفاصيل المتقدمة في لوحة التقدم'),
    ('weekly_report',        false, 'تقرير الأسبوع')
) as f (feature, free_enabled, description)
cross join (values ('free'), ('plus'), ('family')) as p (plan);

insert into public.feature_configurations (feature, plan, enabled, description) values
    ('accept_local_subscriptions', null, false,
     'Count subscription rows with environment local or xcode. Local development only; never true in the cloud.');

-- ----------------------------------------------------------------------------
--  Access
-- ----------------------------------------------------------------------------
--  Supabase's default privileges hand every new table to anon and
--  authenticated in full, so access is revoked explicitly and then granted
--  back to exactly what is needed: read-only, for signed-in parents.

alter table public.plan_limits            enable row level security;
alter table public.plan_products          enable row level security;
alter table public.credit_costs           enable row level security;
alter table public.plan_quotas            enable row level security;
alter table public.feature_configurations enable row level security;

create policy "plan limits readable when signed in"
    on public.plan_limits for select to authenticated using (true);
create policy "plan products readable when signed in"
    on public.plan_products for select to authenticated using (true);
create policy "credit costs readable when signed in"
    on public.credit_costs for select to authenticated using (true);
create policy "plan quotas readable when signed in"
    on public.plan_quotas for select to authenticated using (true);
create policy "feature configurations readable when signed in"
    on public.feature_configurations for select to authenticated using (true);

revoke all on public.plan_limits, public.plan_products, public.credit_costs,
              public.plan_quotas, public.feature_configurations
    from public, anon, authenticated;

grant select on public.plan_limits, public.plan_products, public.credit_costs,
                public.plan_quotas, public.feature_configurations
    to authenticated;

grant select, insert, update, delete on public.plan_limits, public.plan_products,
    public.credit_costs, public.plan_quotas, public.feature_configurations
    to service_role;
