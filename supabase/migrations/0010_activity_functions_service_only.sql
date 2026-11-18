-- ============================================================================
--  Anees — points and time are written by the backend only
-- ============================================================================
--  touch_child_activity adds points and moves the streak; add_child_time adds
--  measured time. Both are security definer, and until now a signed-in
--  parent's token could call them through PostgREST. 0006 stopped a parent
--  reaching *another* family's child, but not their own:
--
--      POST /rest/v1/rpc/touch_child_activity
--      {"target_child": "<my child>", "kind": "game", "earned_points": 1000000}
--
--  The iOS app never calls either function. The backend called them with the
--  parent's token; it now uses the service role (ServiceContext.service_token)
--  after confirming ownership itself. So EXECUTE goes to the service role
--  alone.
--
--  The ownership check inside both functions stays: it costs nothing and
--  still refuses if a grant is ever widened again.
-- ============================================================================

revoke all on function public.touch_child_activity(uuid, activity_kind, integer, smallint)
    from public, anon, authenticated;
grant execute on function public.touch_child_activity(uuid, activity_kind, integer, smallint)
    to service_role;

revoke all on function public.add_child_time(uuid, activity_kind, integer)
    from public, anon, authenticated;
grant execute on function public.add_child_time(uuid, activity_kind, integer)
    to service_role;
