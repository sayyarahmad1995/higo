-- Stable logical security and migration inventory. No password verifiers.
-- Run with psql -XAt -v ON_ERROR_STOP=1 in the application database.
SELECT 'database',datname,pg_get_userbyid(datdba),coalesce(datacl::text,'')
FROM pg_database WHERE datname=current_database();
SELECT 'role',rolname,rolsuper,rolinherit,rolcreaterole,rolcreatedb,rolcanlogin,rolreplication,rolbypassrls,rolconnlimit,coalesce(rolconfig::text,'')
FROM pg_roles WHERE rolname !~ '^pg_' ORDER BY rolname;
SELECT 'membership',pg_get_userbyid(roleid),pg_get_userbyid(member),pg_get_userbyid(grantor),admin_option,inherit_option,set_option
FROM pg_auth_members WHERE pg_get_userbyid(member) !~ '^pg_' ORDER BY 2,3,4;
SELECT 'schema',nspname,pg_get_userbyid(nspowner),coalesce(nspacl::text,'')
FROM pg_namespace WHERE nspname IN ('core','administration','migration','public') ORDER BY nspname;
SELECT 'relation',n.nspname,c.relname,c.relkind,pg_get_userbyid(c.relowner),coalesce(c.relacl::text,'')
FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('core','administration','migration') ORDER BY 2,3;
SELECT 'function',n.nspname,p.proname,pg_get_function_identity_arguments(p.oid),pg_get_userbyid(p.proowner),coalesce(p.proacl::text,'')
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
WHERE n.nspname IN ('core','administration','migration') ORDER BY 2,3,4;
SELECT 'default_acl',pg_get_userbyid(defaclrole),coalesce(nspname,''),defaclobjtype,defaclacl::text
FROM pg_default_acl LEFT JOIN pg_namespace ON pg_namespace.oid=defaclnamespace ORDER BY 2,3,4;
SELECT 'extension',extname,extversion,nspname,pg_get_userbyid(extowner)
FROM pg_extension JOIN pg_namespace ON pg_namespace.oid=extnamespace ORDER BY extname;
SELECT 'ledger',version,name,domain,checksum,applied_at,execution_ms,applied_by,release_ref,historical_version,historical_checksum,reconciled_at
FROM migration.schema_migrations ORDER BY version;
