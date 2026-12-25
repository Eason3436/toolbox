-- Only run in a disposable test database. Never claim an existing inbox.
begin;
do $$ begin
 if exists(select from public.ios_devices) or exists(select from enrecall_private.pending)
   or exists(select from enrecall_private.usage) then raise exception 'Use an empty test database'; end if;
end $$;
do $$
declare c text:=replace(gen_random_uuid()::text,'-',''); h text:=public.ios_code_hash(c); p jsonb; i int; r text;
begin
 if has_function_privilege('anon','public.ios_reserve_claude(text,integer,integer)','execute') or has_schema_privilege('anon','enrecall_private','usage') then raise exception 'acl'; end if;
 p:='{"v":1,"decks":[],"cards":[],"logs":[],"card_ids":[]}'::jsonb;
 set local role anon;
 perform public.ios_register_device(c);
 perform public.ios_register_device(c);
 begin perform public.ios_push_snapshot(c,p); raise exception 'pending snapshot'; exception when sqlstate 'PT403' then null; end;
 begin perform public.ios_claim_inbox(c); raise exception 'pending inbox'; exception when sqlstate 'PT403' then null; end;
 for i in 1..2 loop perform public.ios_register_device(c||i); end loop;
 begin perform public.ios_register_device(c||3); raise exception 'signup rate'; exception when sqlstate 'PT429' then null; end;
 reset role;
 insert into public.ios_devices(code_hash) values(h);
 set local role service_role;
 if public.ios_reserve_claude(h,100,16000)<>'unauthorized' then raise exception 'unapproved'; end if;
 reset role;
 update public.ios_devices set claude_allowed=true where code_hash=h;
 set local role service_role;
 for i in 1..15 loop
 if public.ios_reserve_claude(h,100,16000)<>'ok' then raise exception 'reserve'; end if;
 end loop;
 if public.ios_reserve_claude(h,100,16000) is distinct from 'rate_limited' then raise exception 'rpm'; end if;
 reset role;
 if (select day_count from enrecall_private.usage where scope='claude:global')<>15 then raise exception 'global leak'; end if;
 update enrecall_private.usage set minute_count=0,day_count=100 where scope='claude:'||h;
 if public.ios_reserve_claude(h,100,16000) is distinct from 'quota_exhausted' then raise exception 'day'; end if;
 set local role anon;
 perform public.ios_register_device(c);
 perform public.ios_claim_inbox(c);
 begin perform public.ios_push_snapshot(c,'{}'); raise exception 'schema'; exception when sqlstate '22023' then null; end;
 begin perform public.ios_push_snapshot(c,p||jsonb_build_object('padding',repeat('x',2097152))); raise exception 'size'; exception when sqlstate 'PT413' then null; end;
 for i in 1..12 loop perform public.ios_push_snapshot(c,p); end loop;
 begin perform public.ios_push_snapshot(c,p); raise exception 'frequency'; exception when sqlstate 'PT429' then null; end;
 perform public.ios_unregister_device(c);
 reset role;
 if exists(select from public.ios_snapshots where code_hash=h) then raise exception 'revoke'; end if;
end $$; select 'passed' test;
rollback;
