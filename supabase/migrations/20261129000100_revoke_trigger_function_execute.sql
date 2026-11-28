-- handle_new_user() is a SECURITY DEFINER trigger function. Triggers don't
-- need callers to hold EXECUTE, so nobody should be able to call it over the
-- REST API (/rest/v1/rpc/handle_new_user). Flagged by Supabase's advisor
-- (lints 0028/0029). The sign-up trigger keeps working.
revoke execute on function public.handle_new_user() from public, anon, authenticated;

-- set_updated_at() is an ordinary (invoker) trigger function; it also has no
-- reason to be callable directly.
revoke execute on function public.set_updated_at() from public, anon, authenticated;
