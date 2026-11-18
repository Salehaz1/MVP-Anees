-- ============================================================================
--  Anees — a local Plus subscription for the sample family (LOCAL ONLY)
-- ============================================================================
--  Runs after 0001_sample_data.sql. Never apply this to the cloud project.
--
--  Without it the sample parent سارة is on the free plan, which keeps one
--  child active: يوسف would be paused by the child-limit trigger as soon as
--  0001 inserts him. This gives the family a Plus subscription so ليان and
--  يوسف both stay active and every activity is open.
--
--  The row is environment = local. Two switches must both be on for it to
--  count, and both are on only on this Mac:
--    • accept_local_subscriptions, set to true below (false in the migration,
--      and never set in the cloud)
--    • the backend's APP_ENV=local (it ignores local rows otherwise)
--
--  Re-runnable: the flag is an update, the subscription upserts by its
--  original transaction id.
-- ============================================================================

update public.feature_configurations
   set enabled = true
 where feature = 'accept_local_subscriptions' and plan is null;

select public.apply_subscription_state(
    target_parent             => '5a5a0000-0000-4000-8000-000000000001',
    p_original_transaction_id => 'local-sample-plus-0001',
    p_latest_transaction_id   => 'local-sample-plus-0001',
    p_product_id              => 'com.anees.plus.annual',
    p_status                  => 'active',
    p_environment             => 'local',
    p_original_purchase_at    => now() - interval '14 days',
    p_period_anchor_at        => now() - interval '14 days',
    -- A year from whenever the database was last reset.
    p_expires_at              => now() - interval '14 days' + interval '1 year',
    p_app_account_token       => '5a5a0000-0000-4000-8000-000000000001'
);
