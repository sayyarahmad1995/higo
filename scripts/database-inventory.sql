-- Stable logical security and migration inventory. No password verifiers.
-- Compare effective ACL entries, including grantor and grant option. NULL ACL
-- means the object's built-in default, not an empty privilege set. Sort entries
-- because ACL array order is not semantically meaningful.
-- Run with psql -XAt -v ON_ERROR_STOP=1 in the application database.
SELECT 'database',datname,pg_get_userbyid(datdba),ARRAY(SELECT a::text FROM unnest(coalesce(datacl,acldefault('d',datdba))) AS a ORDER BY a::text)::text
FROM pg_database WHERE datname=current_database();
SELECT 'role',rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolreplication,rolbypassrls,rolconnlimit,coalesce(rolconfig::text,'')
FROM pg_roles WHERE rolname !~ '^pg_' ORDER BY rolname;
SELECT 'membership',pg_get_userbyid(roleid),pg_get_userbyid(member),pg_get_userbyid(grantor),admin_option,inherit_option,set_option
FROM pg_auth_members WHERE pg_get_userbyid(member) !~ '^pg_' ORDER BY 2,3,4;
SELECT 'schema',nspname,pg_get_userbyid(nspowner),ARRAY(SELECT a::text FROM unnest(coalesce(nspacl,acldefault('n',nspowner))) AS a ORDER BY a::text)::text
FROM pg_namespace WHERE nspname IN ('core','administration','migration','public') ORDER BY nspname;
SELECT 'relation',n.nspname,c.relname,c.relkind,pg_get_userbyid(c.relowner),ARRAY(SELECT a::text FROM unnest(coalesce(c.relacl,acldefault((CASE WHEN c.relkind='S' THEN 's' ELSE 'r' END)::"char",c.relowner))) AS a ORDER BY a::text)::text
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('core','administration','migration') AND c.relkind IN ('r','p','v','m','S','f') ORDER BY 2,3;
SELECT 'function',n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_userbyid(p.proowner),ARRAY(SELECT a::text FROM unnest(coalesce(p.proacl,acldefault('f',p.proowner))) AS a ORDER BY a::text)::text
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname IN ('core','administration','migration') ORDER BY 2,3,4;
SELECT 'default_acl',pg_get_userbyid(defaclrole),coalesce(nspname,''),defaclobjtype,ARRAY(SELECT a::text FROM unnest(defaclacl) AS a ORDER BY a::text)::text
FROM pg_default_acl LEFT JOIN pg_namespace ON pg_namespace.oid=defaclnamespace ORDER BY 2,3,4;
SELECT 'extension',extname,extversion,nspname,pg_get_userbyid(extowner)
FROM pg_extension JOIN pg_namespace ON pg_namespace.oid=extnamespace ORDER BY extname;
SELECT 'ledger',version,name,domain,checksum,applied_at,execution_ms,applied_by,release_ref,historical_version,historical_checksum,reconciled_at
FROM migration.schema_migrations ORDER BY version;
