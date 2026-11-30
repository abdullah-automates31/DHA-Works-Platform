select p.proname as name, pg_get_function_arguments(p.oid) as args, p.pronargdefaults as defaults, p.pronargs as nargs,
  has_function_privilege('authenticated', p.oid, 'execute') as auth_exec, has_function_privilege('anon', p.oid, 'execute') as anon_exec
from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' order by 1;
