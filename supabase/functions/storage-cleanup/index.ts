// storage-cleanup: deletes the files friends had added to nights that are gone.
//
// NOT DEPLOYED. Ben deploys it after applying
// supabase/migrations/20261222150000_supabase_audit_low_fixes.sql, with JWT verification off (the
// webhook secret is the gate, as for push-notify):
//   supabase functions deploy storage-cleanup --no-verify-jwt
// It reads PUSH_WEBHOOK_SECRET, which push-notify already needs, and SUPABASE_URL and
// SUPABASE_SERVICE_ROLE_KEY, which Supabase provides.
//
// Deleting a night queues the files other people added to it (lore_private.storage_cleanup_queue).
// pg_cron calls this hourly when the queue isn't empty (lore_private.send_storage_cleanup). It takes
// nothing from the call: which files go comes from the database, and only through the Storage API,
// because deleting a row in SQL would leave the file behind.
//
// Tests (offline, no secrets): deno test supabase/functions/storage-cleanup/

import { createClient } from "npm:@supabase/supabase-js@2";
import { timeoutFetch } from "../_shared/timeout.ts";
import { handleRequest, type QueuedFile } from "./lib.ts";

declare const EdgeRuntime: { waitUntil(promise: Promise<unknown>): void } | undefined;

const db = createClient(
  Deno.env.get("SUPABASE_URL") ?? "",
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "",
  { auth: { persistSession: false, autoRefreshToken: false }, global: { fetch: timeoutFetch() } },
);

Deno.serve((req) =>
  handleRequest(req, {
    secret: () => Deno.env.get("PUSH_WEBHOOK_SECRET"),
    take: async (limit) => {
      const { data, error } = await db.rpc("take_storage_cleanup", { p_limit: limit });
      if (error) throw new Error(`take_storage_cleanup: ${error.message}`);
      return (data ?? []) as QueuedFile[];
    },
    remove: async (bucket, names) => {
      const { error } = await db.storage.from(bucket).remove(names);
      if (error) throw new Error(`${bucket}: ${error.message}`);
    },
    finish: async (ids) => {
      const { data, error } = await db.rpc("finish_storage_cleanup", { p_ids: ids });
      if (error) throw new Error(`finish_storage_cleanup: ${error.message}`);
      return (data ?? 0) as number;
    },
    background: (work) => {
      if (typeof EdgeRuntime !== "undefined") EdgeRuntime.waitUntil(work);
    },
  })
);
