import { createAccountDeletionHandler } from "../_shared/account_lifecycle.ts";
import { createAccountRuntime } from "../_shared/account_runtime.ts";

if (import.meta.main) {
  const runtime = createAccountRuntime();
  Deno.serve(createAccountDeletionHandler(runtime.verifier, runtime.service));
}
