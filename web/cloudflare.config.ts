import { bindings, defineConfig, exports } from "cf/config";
import * as entrypoint from "./src/index.ts" with { type: "cf-worker" };

export default defineConfig({
	accountId: "0541ee774a215eeb782d626ffbbc8e6f",
	worker: {
		name: "family-translator",
		compatibilityDate: "2026-11-28",
		entrypoint,
		workersDev: true,
		observability: { enabled: true, redactQueryString: true, traces: { enabled: true, headSamplingRate: 0.1 } },
		exports: { ConversationRoom: exports.durableObject({ storage: "sqlite" }) },
		env: {
			CREATE_LIMIT: bindings.rateLimit({ namespace: "4281005", simple: { limit: 20, period: 60 } }),
		},
	},
});
