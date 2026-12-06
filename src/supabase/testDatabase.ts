import { PGlite } from "@electric-sql/pglite";
import schemaSql from "./schema.sql?raw";

/**
 * Test helper: an in-memory Postgres (PGlite, compiled to WebAssembly) with
 * schema.sql loaded, for the database tests next to this file. Not used by
 * the app.
 */

/** Stand-ins for what Supabase provides: auth.uid(), auth.users and its roles. */
const SUPABASE_STUBS = `
  CREATE ROLE anon;
  CREATE ROLE authenticated;
  CREATE SCHEMA auth;
  CREATE TABLE auth.users (id uuid PRIMARY KEY, email text, raw_user_meta_data jsonb);
  CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
    AS $$ SELECT nullif(current_setting('test.uid', true), '')::uuid $$;
  CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql AS $$ SELECT 'authenticated' $$;
  CREATE FUNCTION uuid_generate_v4() RETURNS uuid LANGUAGE sql AS $$ SELECT gen_random_uuid() $$;
`;

/** A new database with the Supabase stand-ins, schema.sql and Supabase's default grants. */
export async function createSchemaDatabase(): Promise<PGlite> {
  const db = new PGlite();
  await db.exec(SUPABASE_STUBS);
  // PGlite has no extensions to install; uuid_generate_v4 is stubbed above
  await db.exec(schemaSql.replace(/^CREATE EXTENSION.*$/m, ""));
  await db.exec(`
    GRANT USAGE ON SCHEMA public, auth TO authenticated;
    GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO authenticated;
  `);
  return db;
}
