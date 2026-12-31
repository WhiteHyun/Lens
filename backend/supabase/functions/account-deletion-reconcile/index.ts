import { createClient } from "@supabase/supabase-js";
import { readAccountRuntimeConfig } from "../_shared/account_runtime.ts";

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const claimableStatuses = new Set(["requested", "auth_delete_failed", "auth_deleted"]);

interface ClaimedDeletion {
  readonly id: string;
  readonly userId: string;
  readonly status: "requested" | "auth_delete_failed" | "auth_deleted";
}

const configuration = readAccountRuntimeConfig();
const client = createClient(
  configuration.supabaseURL.toString(),
  configuration.serviceRoleKey,
  { auth: { autoRefreshToken: false, persistSession: false } },
);

Deno.serve(async (request) => {
  const requestId = request.headers.get("x-request-id")?.slice(0, 80) || crypto.randomUUID();
  if (request.method !== "POST") {
    return jsonResponse(405, "method_not_allowed", requestId);
  }
  if (
    !secureEquals(
      request.headers.get("authorization") ?? "",
      `Bearer ${configuration.serviceRoleKey}`,
    )
  ) {
    return jsonResponse(401, "authentication_required", requestId);
  }

  const { data, error } = await client.rpc("lens_claim_account_deletions", { p_limit: 1 });
  if (error || !Array.isArray(data)) {
    return jsonResponse(503, "dependency_unavailable", requestId);
  }

  let jobs: ClaimedDeletion[];
  try {
    jobs = data.map(claimedDeletion);
  } catch {
    return jsonResponse(503, "dependency_unavailable", requestId);
  }

  let completed = 0;
  let failed = 0;
  for (const job of jobs) {
    try {
      await reconcileDeletion(job, requestId);
      completed += 1;
    } catch (error) {
      failed += 1;
      const errorCode = error instanceof Error ? error.message : "deletion_reconciliation_failed";
      await recordFailure(job.id, errorCode);
    }
  }

  return new Response(JSON.stringify({ completed, failed, requestId }), {
    status: 200,
    headers: responseHeaders(requestId),
  });
});

async function reconcileDeletion(job: ClaimedDeletion, requestId: string): Promise<void> {
  if (job.status !== "auth_deleted") {
    try {
      const { error: authError } = await client.auth.admin.deleteUser(job.userId, true);
      if (authError && authError.status !== 404) throw authError;
    } catch {
      throw new Error("auth_delete_failed");
    }

    const { error: checkpointError } = await client.rpc("lens_mark_account_auth_deleted", {
      p_job_id: job.id,
    });
    if (checkpointError) throw new Error("auth_checkpoint_failed");
  }

  const { error: completionError } = await client.rpc("lens_complete_account_deletion", {
    p_job_id: job.id,
    p_request_id: lifecycleEventRequestID(requestId, job.id, "complete"),
  });
  if (completionError) throw new Error("domain_completion_failed");
}

async function recordFailure(jobId: string, errorCode: string): Promise<void> {
  try {
    await client.rpc("lens_mark_account_deletion_failure", {
      p_job_id: jobId,
      p_error_code: errorCode,
      p_retry_after_seconds: 60,
    });
  } catch {
    return;
  }
}

function lifecycleEventRequestID(requestId: string, jobId: string, checkpoint: string): string {
  const suffix = `:${jobId}:${checkpoint}`;
  return `${requestId.slice(0, Math.max(0, 128 - suffix.length))}${suffix}`;
}

function claimedDeletion(value: unknown): ClaimedDeletion {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new Error("invalid_claim");
  }
  const row = value as Record<string, unknown>;
  if (
    typeof row.job_id !== "string" ||
    !uuidPattern.test(row.job_id) ||
    typeof row.supabase_user_id !== "string" ||
    !uuidPattern.test(row.supabase_user_id) ||
    typeof row.job_status !== "string" ||
    !claimableStatuses.has(row.job_status)
  ) {
    throw new Error("invalid_claim");
  }
  return {
    id: row.job_id,
    userId: row.supabase_user_id,
    status: row.job_status as ClaimedDeletion["status"],
  };
}

function jsonResponse(status: number, code: string, requestId: string): Response {
  return new Response(JSON.stringify({ code, requestId }), {
    status,
    headers: responseHeaders(requestId),
  });
}

function responseHeaders(requestId: string): HeadersInit {
  return {
    "cache-control": "no-store",
    "content-type": "application/json; charset=utf-8",
    "x-request-id": requestId,
  };
}

function secureEquals(lhs: string, rhs: string): boolean {
  const lhsBytes = new TextEncoder().encode(lhs);
  const rhsBytes = new TextEncoder().encode(rhs);
  if (lhsBytes.length !== rhsBytes.length) return false;
  let difference = 0;
  for (let index = 0; index < lhsBytes.length; index += 1) {
    difference |= lhsBytes[index] ^ rhsBytes[index];
  }
  return difference === 0;
}
