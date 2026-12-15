do $$
declare
  sample text := upper(substr(replace(gen_random_uuid()::text,'-',''),1,24));
  a text := repeat('a',64);
  b text := repeat('b',64);
begin
  sample := translate(sample,'0189','WXYZ');
  if has_table_privilege('anon','tasklens_private.invites','select') or
     not has_function_privilege('anon','public.tasklens_activate(text,text)','execute') then
    raise exception 'wrong privileges';
  end if;
  begin
    insert into tasklens_private.invites(code_hash) values(encode(sha256(convert_to(sample,'UTF8')),'hex'));
    if not public.tasklens_activate(sample,a) then raise exception 'first activation'; end if;
    if public.tasklens_activate(sample,b) then raise exception 'second device'; end if;
    if not public.tasklens_activate(null,a) then raise exception 'recheck'; end if;
    if public.tasklens_activate(null,b) then raise exception 'unknown device'; end if;
    raise sqlstate 'TL001';
  exception when sqlstate 'TL001' then null;
  end;
end;
$$;
