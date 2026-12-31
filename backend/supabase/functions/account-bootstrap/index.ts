import { createBootstrapHandler } from "../_shared/account_lifecycle.ts";
import { createAccountRuntime } from "../_shared/account_runtime.ts";

if (import.meta.main) {
  const runtime = createAccountRuntime();
  Deno.serve(createBootstrapHandler(runtime.verifier, runtime.service));
}
