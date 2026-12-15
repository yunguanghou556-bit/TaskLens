do $$
declare
  sample_a text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 24));
  sample_b text := upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 24));
  dev1 text := repeat('a', 64);
  dev2 text := repeat('b', 64);
  dev3 text := repeat('c', 64);
  uid_a text := 'test-user-' || gen_random_uuid()::text;
  uid_b text := 'test-user-' || gen_random_uuid()::text;
  uid_c text := 'test-user-' || gen_random_uuid()::text;
  res jsonb;
  row_cnt int;
  payload_hash text := repeat('1', 64);
  payload_hash_2 text := repeat('2', 64);
begin
  sample_a := translate(sample_a, '0189', 'WXYZ');
  sample_b := translate(sample_b, '0189', 'WXYZ');

  if has_table_privilege('anon', 'tasklens_private.invites', 'select')
     or has_table_privilege('anon', 'tasklens_private.user_devices', 'select')
     or has_table_privilege('authenticated', 'tasklens_private.invites', 'select')
     or has_table_privilege('authenticated', 'tasklens_private.user_devices', 'select')
     or has_table_privilege('anon', 'public.user_backups', 'select')
     or has_function_privilege('anon', 'public.tasklens_bind_account(text,text)', 'execute')
     or has_function_privilege('anon', 'public.tasklens_restore_device(text,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.tasklens_bind_account(text,text)', 'execute')
     or not has_function_privilege('authenticated', 'public.tasklens_restore_device(text,text)', 'execute') then
    raise exception 'privilege configuration mismatch';
  end if;

  begin
    insert into tasklens_private.invites(code_hash)
    values
      (encode(sha256(convert_to(sample_a, 'UTF8')), 'hex')),
      (encode(sha256(convert_to(sample_b, 'UTF8')), 'hex'));

    -- 1. 设备1用邀请码A激活
    if not public.tasklens_activate(sample_a, dev1) then
      raise exception 'device 1 initial activation failed';
    end if;

    -- 2. 未绑码的账号C不能通过恢复入口绕过门禁
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_c, 'role', 'authenticated')::text, true);
    res := public.tasklens_restore_device(dev3, 'device3');
    if (res->>'ok')::boolean or res->>'code' <> 'account_not_bound' then
      raise exception 'unbound account should be rejected: %', res;
    end if;

    -- 3. 账号A在设备1绑定，且幂等可重复调用
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_a, 'role', 'authenticated')::text, true);
    res := public.tasklens_bind_account(dev1, 'phone-1');
    if not (res->>'ok')::boolean or res->>'code' <> 'bound' then
      raise exception 'account A bind failed: %', res;
    end if;
    res := public.tasklens_bind_account(dev1, 'phone-1');
    if not (res->>'ok')::boolean or res->>'code' <> 'already_bound' then
      raise exception 'account A idempotent bind failed: %', res;
    end if;

    -- 4. 账号B尝试绑定设备1所属同一邀请码应被拒绝
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_b, 'role', 'authenticated')::text, true);
    res := public.tasklens_bind_account(dev1, 'phone-b');
    if (res->>'ok')::boolean or res->>'code' <> 'invite_bound_other' then
      raise exception 'other account bind on same invite should fail: %', res;
    end if;

    -- 5. 已绑定的邀请码A不能在dev2上被匿名再次兑换
    if public.tasklens_activate(sample_a, dev2) then
      raise exception 'bound invite must not be redeemed again';
    end if;

    -- 6. 账号A在设备2登录恢复成功，并且dev2被tasklens_activate(null, dev2)放行
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_a, 'role', 'authenticated')::text, true);
    res := public.tasklens_restore_device(dev2, 'tablet-2');
    if not (res->>'ok')::boolean or res->>'code' <> 'restored' then
      raise exception 'multi-device restore failed: %', res;
    end if;
    if not public.tasklens_activate(null, dev2) then
      raise exception 'restored device 2 recheck failed';
    end if;

    -- 7. 备份与乐观锁测试（通过 authenticated + RLS）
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

    -- 8. 跨账号 RLS 隔离：账号B激活invite_b并绑定后看不到账号A的备份
    reset role;
    if not public.tasklens_activate(sample_b, dev3) then
      raise exception 'invite B activation failed';
    end if;
    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_b, 'role', 'authenticated')::text, true);
    res := public.tasklens_bind_account(dev3, 'phone-b');
    if not (res->>'ok')::boolean then
      raise exception 'account B bind failed: %', res;
    end if;
    set local role authenticated;
    select count(*) into row_cnt from public.user_backups where user_id = uid_a;
    if row_cnt <> 0 then
      raise exception 'RLS leaked account A backup to account B';
    end if;

    -- 9. 停用邀请码A后，dev1、dev2与账号A备份均立即失效
    reset role;
    update tasklens_private.invites
      set disabled = true
    where code_hash = encode(sha256(convert_to(sample_a, 'UTF8')), 'hex');

    if public.tasklens_activate(null, dev1) or public.tasklens_activate(null, dev2) then
      raise exception 'disabled invite devices must fail recheck';
    end if;

    perform set_config('request.jwt.claims', jsonb_build_object('sub', uid_a, 'role', 'authenticated')::text, true);
    res := public.tasklens_restore_device(dev2, 'tablet-2');
    if (res->>'ok')::boolean or res->>'code' <> 'invite_disabled' then
      raise exception 'disabled invite should reject restore: %', res;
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
