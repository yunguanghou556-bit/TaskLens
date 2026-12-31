do $$
declare
  dev1 text := repeat('a', 64);
  dev2 text := repeat('b', 64);
  dev3 text := repeat('c', 64);
  uid_a text := 'test-user-' || gen_random_uuid()::text;
  uid_b text := 'test-user-' || gen_random_uuid()::text;
  res jsonb;
  row_cnt int;
  payload_hash text := repeat('1', 64);
  payload_hash_2 text := repeat('2', 64);
begin
  if has_table_privilege('anon', 'tasklens_private.backup_accounts', 'select')
     or has_table_privilege('anon', 'tasklens_private.user_devices', 'select')
     or has_table_privilege('authenticated', 'tasklens_private.backup_accounts', 'select')
     or has_table_privilege('authenticated', 'tasklens_private.user_devices', 'select')
     or has_table_privilege('anon', 'public.user_backups', 'select')
     or has_function_privilege('anon', 'public.tasklens_restore_device(text,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.tasklens_restore_device(text,text)', 'execute') then
    raise exception 'privilege configuration mismatch';
  end if;

  begin
    perform set_config('request.jwt.claims', '{}', true);
    res := public.tasklens_restore_device(dev1, 'phone');
    if res->>'code' is distinct from 'unauthenticated' then
      raise exception 'login required: %', res;
    end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_a, 'role', 'authenticated')::text, true);
    set local role authenticated;
    res := public.tasklens_restore_device('bad', 'test');
    if res->>'code' is distinct from 'invalid_installation' then
      raise exception 'invalid device accepted: %', res;
    end if;
    res := public.tasklens_restore_device(dev1, 'phone');
    if res->>'ok' is distinct from 'true' then raise exception 'new account failed: %', res; end if;
    perform public.tasklens_restore_device(dev1, 'phone');
    perform public.tasklens_restore_device(dev2, 'tablet');
    res := public.tasklens_account_status(dev2);
    if res->>'device_count' is distinct from '2'
      or res->>'current_device_registered' is distinct from 'true' then
      raise exception 'device registration failed: %', res;
    end if;

    -- 备份与乐观锁测试（通过 authenticated + RLS）
    set local role authenticated;
    res := public.tasklens_save_backup(
      1, 0, false,
      '{"tasks":[{"id":"t1","title":"demo"}]}'::jsonb,
      payload_hash,
      '{"taskCount":1}'::jsonb,
      'phone-1'
    );
    if not (res->>'ok')::boolean or (res->>'backup_revision')::int <> 1 then
      raise exception 'first backup failed: %', res;
    end if;

    -- 预期版本号不匹配时触发 revision_conflict
    res := public.tasklens_save_backup(
      1, 0, false,
      '{"tasks":[]}'::jsonb,
      payload_hash_2,
      '{"taskCount":0}'::jsonb,
      'tablet-2'
    );
    if (res->>'ok')::boolean or res->>'code' <> 'revision_conflict' then
      raise exception 'expected revision conflict, got: %', res;
    end if;

    -- Account B must not see A's backups.
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_b, 'role', 'authenticated')::text, true);
    res := public.tasklens_restore_device(dev3, 'phone-b');
    if res->>'ok' is distinct from 'true' then
      raise exception 'account B registration failed: %', res;
    end if;
    set local role authenticated;
    select count(*) into row_cnt from public.user_backups where user_id = uid_a;
    if row_cnt <> 0 then
      raise exception 'RLS leaked account A backup to account B';
    end if;

    reset role;
    update tasklens_private.backup_accounts set disabled = true where user_id = uid_a;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_a, 'role', 'authenticated')::text, true);
    res := public.tasklens_restore_device(dev2, 'tablet-2');
    if (res->>'ok')::boolean or res->>'code' <> 'account_inactive' then
      raise exception 'disabled account should reject restore: %', res;
    end if;

    set local role authenticated;
    select count(*) into row_cnt from public.user_backups;
    if row_cnt <> 0 then
      raise exception 'disabled account must not read backups';
    end if;

    reset role;
    raise sqlstate 'TL002';
  exception when sqlstate 'TL002' then
    reset role;
  end;
end;
$$;
