-- Teste de segurança do banco. Roda tudo numa transação e desfaz no final:
-- nada fica gravado. O resultado aparece como mensagem de erro começando com
-- "RESULTADO". Tudo deve vir "ok", com viewer/estranho alterou=0 e estranho vê=0.
do $$
declare a uuid:='00000000-0000-4000-8000-0000000000a1'; b uuid:='00000000-0000-4000-8000-0000000000b2'; c uuid:='00000000-0000-4000-8000-0000000000c3';
ws uuid; n int; res text:=''; v bigint;
begin
  insert into private.allowed_emails values ('teste-a@exemplo.invalid'),('teste-b@exemplo.invalid'),('teste-c@exemplo.invalid');
  insert into auth.users(id,email,aud,role) values (a,'teste-a@exemplo.invalid','authenticated','authenticated'),(b,'teste-b@exemplo.invalid','authenticated','authenticated'),(c,'teste-c@exemplo.invalid','authenticated','authenticated');
  begin insert into auth.users(id,email) values (gen_random_uuid(),'intruso@exemplo.invalid'); res:=res||'FALHA conta não liberada criada; '; exception when others then res:=res||'ok cadastro bloqueado; '; end;

  perform set_config('request.jwt.claims', json_build_object('sub',a,'role','authenticated')::text, true);
  set local role authenticated;
  select workspace_id into ws from public.ensure_workspace();
  insert into public.documents(workspace_id,key,data) values (ws,'painel','{"x":1}');
  update public.documents set data='{"x":2}', version=2 where workspace_id=ws and key='painel';
  begin update public.documents set data='{"x":3}', version=2 where workspace_id=ws and key='painel'; res:=res||'FALHA conflito aceito; '; exception when others then res:=res||'ok conflito barrado; '; end;
  select count(*) into n from public.document_history where workspace_id=ws; res:=res||'histórico='||n||'; ';
  begin insert into public.workspaces(name,owner_id) values ('x',a); res:=res||'FALHA insert direto ws; '; exception when others then res:=res||'ok insert direto ws barrado; '; end;
  perform public.set_member(ws,'teste-b@exemplo.invalid','viewer');
  reset role;

  perform set_config('request.jwt.claims', json_build_object('sub',b,'role','authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.documents where workspace_id=ws; res:=res||'viewer lê='||n||'; ';
  update public.documents set data='{"hack":1}', version=version+1 where workspace_id=ws; get diagnostics n = row_count; res:=res||'viewer alterou='||n||'; ';
  begin perform public.set_member(ws,'teste-c@exemplo.invalid','editor'); res:=res||'FALHA viewer convidou; '; exception when others then res:=res||'ok viewer não convida; '; end;
  reset role;

  perform set_config('request.jwt.claims', json_build_object('sub',c,'role','authenticated')::text, true);
  set local role authenticated;
  select count(*) into n from public.documents where workspace_id=ws; res:=res||'estranho vê='||n||'; ';
  select count(*) into n from public.document_history where workspace_id=ws; res:=res||'estranho vê histórico='||n||'; ';
  update public.documents set data='{}', version=version+1 where workspace_id=ws; get diagnostics n = row_count; res:=res||'estranho alterou='||n||'; ';
  begin insert into public.documents(workspace_id,key,data) values (ws,'golpini','{}'); res:=res||'FALHA estranho inseriu; '; exception when others then res:=res||'ok estranho não insere; '; end;
  delete from public.documents where workspace_id=ws; get diagnostics n = row_count; res:=res||'estranho apagou='||n||'; ';
  begin perform public.list_members(ws); res:=res||'FALHA estranho listou membros; '; exception when others then res:=res||'ok estranho não lista membros; '; end;
  reset role;

  set local role anon;
  begin select count(*) into n from public.documents; res:=res||'FALHA anon leu '||n||'; '; exception when others then res:=res||'ok anon sem acesso; '; end;
  begin perform public.ensure_workspace(); res:=res||'FALHA anon rpc; '; exception when others then res:=res||'ok anon sem rpc; '; end;
  reset role;
  select version into v from public.documents where workspace_id=ws and key='painel';
  raise exception 'RESULTADO (tudo desfeito): % versão final=%', res, v;
end $$;
