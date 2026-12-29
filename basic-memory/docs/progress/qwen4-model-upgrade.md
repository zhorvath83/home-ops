---
title: qwen4-model-upgrade
type: roadmap
permalink: docs/progress/qwen4-model-upgrade
topic: Measured upgrade of the local chat model from Qwen3.6-35B-A3B to Qwen4-35B-A3B
  on the CPU-only llama-cpp server, with a rollback path at every step
status: dropped
priority: medium
scope: Replace Qwen3.6-35B-A3B UD-Q4_K_XL with Qwen4-35B-A3B UD-Q4_K_XL in ai/llama-cpp
  only if a same-node, same-build bake-off shows no regression in speed, tool calling,
  structured output and multi-slot stability, and equal or better quality on the paperless/sure
  tasks. Two-commit rollout (download first via ConfigMap + Reloader, model switch
  second via Helm) so the multi-GB download never runs inside a Helm upgrade.
rationale: Qwen4-35B-A3B (Apache-2.0, 2026-12-04) is the direct successor in the same
  size and speed class (35B total, ~3B active MoE) and is supported by the deployed
  llama.cpp build. The current model's measured weak spots - sure categorisation 22/41,
  paperless over-tagging (tag precision 0.56), Hungarian factual errors in free chat
  - are exactly where a newer generation can help. A blind swap is not justified -
  there is no DDR4 CPU measurement, no Qwen3.6 vs Qwen4 non-thinking or Hungarian
  comparison, and an open llama.cpp multi-slot bug whose suspect range contains the
  deployed build.
related_areas:
- k8s-workloads
- observability
options:
- A - stay on Qwen3.6 (zero cost, known weaknesses stay)
- B - direct swap without measurement (fast, blind on speed and the multi-slot bug,
  and hits the HelmRelease timeout/rollback trap)
- C - measured swap - fresh baseline, download-only commit, switch commit, bake-off
  with real-data validation, decision rule, cleanup commit (recommended)
---

# qwen4-model-upgrade

Successor evaluation for the chat model chosen in [[local-ai-stack]] (bake-off 2026-10-12). Planning research 2026-12-29. **Dropped 2026-12-29 by owner decision** - Qwen3.6 stays the served model; see Closure.

## Metadata (observation-form, schema validation)

- [topic] Measured upgrade Qwen3.6-35B-A3B -> Qwen4-35B-A3B on ai/llama-cpp
- [status] dropped 2026-12-29 - owner decision, back to Qwen3.6-35B-A3B as before
- [closed] 2026-12-29
- [priority] medium - the backend is near-idle today, the value is in the quality of the paperless/sure/chat tasks
- [created] 2026-12-29
- [effort] M - three small commits, two bake-off runs (~30-40 min each), one real-data validation (~20 min), one ~10 min model download
- [area] k8s-workloads (ai/llama-cpp, consumers selfhosted/sure, selfhosted/paperless-gpt, ai/open-webui), observability (memory and llamacpp:* metrics)

## Current state (verified 2026-12-29)

- [observation] Served model: unsloth/Qwen3.6-35B-A3B-MTP-GGUF @5bc3e238, file Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf (22.85 GB), alias qwen3.6-35b-a3b, no MTP - kubernetes/apps/ai/llama-cpp/app/config/models.conf:2, app/helmrelease.yaml:64-67
- [observation] Server flags: ctx 32768, 2 slots (kv_unified false), 8 threads, flash-attn on, reasoning off, image ghcr.io/ggml-org/llama.cpp server-b13258 - app/helmrelease.yaml:62-81
- [observation] Pod resources: requests cpu 6 / memory 26Gi, limit memory 32Gi - app/helmrelease.yaml:110-116. Max working set over the 7-day Prometheus retention 21.1 GB; idle working set at planning time 12.5 GiB (mmap pages reclaimed while idle)
- [observation] Node: 64 GiB, 26.5 GiB in use at planning time; model PVC is democratic-csi-local-hostpath 50Gi, allowVolumeExpansion false, but the hostpath has no quota - df in the pod shows the node NVMe, 769 GB free
- [observation] Usage over the 7-day retention window: ~67 prompt tokens and ~114 generated tokens in total (llamacpp:prompt_tokens_total, llamacpp:tokens_predicted_total) - the backend is effectively idle, so a ~10 min outage is acceptable
- [observation] Consumers and the model id: sure OPENAI_MODEL qwen3.6-35b-a3b (selfhosted/sure/app/externalsecret.yaml:43); paperless-gpt sends LLM_MODEL gpt-4o only for tiktoken counting (selfhosted/paperless-gpt/app/helmrelease.yaml:73-75); open-webui reads /v1/models, no hardcoded id. llama.cpp in single-model mode ignores the request model field
- [observation] Rollout mechanics: the downloader ConfigMap llama-cpp-download comes from a kustomize configMapGenerator with disableNameSuffixHash (app/kustomization.yaml); the Deployment carries reloader.stakater.com/auto true and kube-system/reloader-reloader is running - a ConfigMap-only change restarts the pod without a Helm upgrade
- [observation] Injected HelmRelease defaults: timeout 10m, upgrade strategy RemediateOnFailure, retries 2, remediateLastFailure true (kubernetes/flux/cluster/ks.yaml:20-50). Deployment progressDeadlineSeconds 600
- [gotcha] Known trap from [[local-ai-stack]]: a HelmRelease change that also triggers a multi-GB download outlives the 10m timeout, Flux rolls back, and the rolled-back pod's downloader prunes the newly listed file. Never combine a download and a model switch in one HelmRelease upgrade

## Research findings (2026-12-29)

Confidence tags - [OFF] official source or verified here via API, [COM] community, [UNV] unverified.

### Model and files

- [fact][OFF] Qwen4-35B-A3B: 35B total, ~3B active (256 experts, 8 routed + 1 shared), native 1M context, text+image+video, Apache-2.0, released 2026-12-04 - https://unsloth.ai/docs/models/qwen4 , https://huggingface.co/Qwen/Qwen4-35B-A3B
- [fact][OFF] Additional ~20B-parameter n-gram embedding table ("engram", tensor per_layer_token_embd) and a built-in MTP head
- [fact][OFF, verified via HF API] unsloth/Qwen4-35B-A3B-GGUF UD-Q4_K_XL is two files in the UD-Q4_K_XL/ folder - Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf 25,096,552,544 B (sha256 a890a0e126b81d9718d67d35f848c6e92d63d25e34984d4d2d663cedb40fd9ce) and -00002-of-00002.gguf 11,520,258,240 B (sha256 419b93856e79a6f2338160d98d3b6b75042c57786af92c3010405b7b808dc4b4); part 2 holds only the engram (IQ4_NL). The repo was still being modified on 2026-12-29 (reported head e1bd2361) - pin a revision and re-read both sha256 at implementation
- [fact][OFF] UD-IQ4_XS alternative: core 20.52 GB + the same 11.52 GB engram file
- [fact][OFF] The core is 2.25 GB larger than the current Qwen3.6 file (25.10 vs 22.85 GB)

### llama.cpp support and flags

- [fact][OFF, verified] Qwen4 support: ggml-org/llama.cpp PR #33626 (merge commit 74e7f446, 2026-12-03); the deployed server-b13258 is 289 commits after it - no image change needed
- [fact][OFF] Engram on disk needs no new flag: --lazy-mode (LLAMA_ARG_LAZY_MODE) default auto loads tensors over 4 GiB on demand; --load-mode (LLAMA_ARG_LOAD_MODE) default auto = mmap. The old --mmap/--mlock flags were removed (#28334) - https://github.com/ggml-org/llama.cpp/blob/master/common/arg.cpp
- [fact][OFF] The Unsloth-recommended -ot per_layer_token_embd=CPU is a no-op here (everything already runs on CPU); --ple is an alias of --shard and only swaps in a different-precision engram - not needed
- [fact][OFF] LLAMA_ARG_REASONING off maps to enable_thinking=false = reasoning effort off (Qwen4 default is thinking on, effort high); same env as today
- [fact][OFF] Split GGUF loading: --model points at -00001-of-00002.gguf, the second part must sit in the same directory under its original name

### Known llama.cpp issues relevant here

- [risk][OFF, verified] #34920 (open): with several slots and prompts over 512 tokens, Qwen4 output collapses into endless "////". Reported on CUDA with -np 4 -kvu; regression between dd3417b (fine) and 8d406b0 (bad). server-b13258 is 199 commits after dd3417b and 1 commit before 8d406b0 - inside the suspect range. Whether CPU with -np 2 and kv_unified false is affected is unknown; the latest build b13799 (2026-12-29) does not fix it (issue still open, CUDA-only candidate fix #34963) - https://github.com/ggml-org/llama.cpp/issues/34920
- [risk][COM] #33970: under tight memory the server prompt cache (--cache-ram) pushes mmap-ed weights out and requests slow from seconds to minutes; mitigated by #34101 (likely in b13258). Relevant because page cache counts against the 32Gi cgroup limit
- [risk][COM] #36078 (open) streaming tool calls can fail with HTTP 500 "Invalid diff"; #35088 (open) non-object tool-call arguments return HTTP 500 - sure chat uses tool calling
- [observation][COM] #33897 tool-call grammar dropped arguments for mixed properties/oneOf schemas - fixed by #33927, included in b13258
- [observation][COM] #33751 (open) output varies with prompt batch splitting - small reproducibility noise in bake-off numbers

### Speed and quality evidence

- [observation][COM] No DDR4 CPU measurement exists. DDR5-5600 i5-13400, UD-Q4_K_M: decode ~15 tok/s flat to long context, prefill 38-41 tok/s, MTP +6-13% - https://jynuu.github.io/blog/qwen4-35b-a3b-deep-dive.html ; i5-13600K, UD-Q2_K_XL: decode 12-14 tok/s, lazy engram saved little RAM (RSS ~19.4 GB, mostly page cache) - https://www.rakibulinux.com/blogs/qwen4-35b-a3b-self-host-cpu-llama-cpp
- [observation][COM] On one L40S GPU Qwen4 decodes ~14% slower than Qwen3.6 at Q4_K_M (129 vs 150 tok/s) - https://note.com/_cyan_/n/n9149ca5d9b98
- [estimate] If the ~14% ratio holds on this node, expect ~6-7 tok/s decode vs today's 7.2-8.1 - right at the owner-revised >= 7 tok/s gate. Must be measured
- [observation][OFF] Official benchmarks compare Qwen4 only with Qwen3.8-Flash-Next, Qwen3.8-27B and Inkling2 Mini, not with Qwen3.6; BFCL v3 tool calling holds across quants except UD-IQ1_S - https://unsloth.ai/docs/models/qwen4
- [gap] No non-thinking, JSON-reliability or Hungarian comparison found for Qwen4 vs Qwen3.6
- [observation][OFF] Recommended non-thinking sampling: temp 0.7, top_p 0.8, top_k 20, min_p 0, presence_penalty 1.5 - not applied in this item (see Out of scope)

## Plan (option C)

Each phase lists its acceptance criteria with a concrete observable. Phases 1, 2 and 4 are one commit each, direct to main or via PR (open question Q1). Bake-off scripts run from the open-webui pod as in [[local-ai-stack]].

### Phase 0 - fresh baseline on the current build (no commit)

- [step] Run tools/llm-bakeoff/bakeoff.py against Qwen3.6 on server-b13258 (the October numbers came from an older build)
- [step] Add a one-off multi-slot test (scratch script under $TMPDIR, not committed): two concurrent requests, each ~1k-token prompt and ~300 generated tokens, repeated 3x; flag any reply with a degenerate repetition (e.g. 20+ identical characters such as "////")
- [criterion] Baseline JSON stored (decode short/HU, ~9k-prompt prefill, paperless 3/3, sure n/12, tool call) and the multi-slot test clean on Qwen3.6 - observable: bakeoff JSON + test output, summarised in this note

### Phase 1 - download-only commit (ConfigMap change, Reloader restart, no Helm upgrade)

- [step] download-models.sh: store each file as /models/$(basename path) and compare basenames in the prune loop, so a repo sub-folder path (UD-Q4_K_XL/...) lands flat next to its split sibling. Same models.conf format
- [step] models.conf: add the two Qwen4 UD-Q4_K_XL lines (pinned revision + sha256 re-read at implementation); keep the Qwen3.6 line
- [step] Validation before commit: kustomize build of the app, shellcheck/pre-commit on the script
- [criterion] After reconcile the pod restarts via Reloader, the init container skips Qwen3.6 (verified marker) and downloads both Qwen4 parts with sha256 OK; the server comes back on Qwen3.6 - observable: init container log, /models listing, /v1/models answers qwen3.6-35b-a3b; HelmRelease generation unchanged
- [note] PVC holds ~59.5 GB for the duration of the bake-off, over the nominal 50Gi request; the hostpath is not quota-enforced and the NVMe has 769 GB free. End state (Qwen4 only, 36.6 GB) fits the request

### Phase 2 - switch commit (Helm upgrade, files already present)

- [step] helmrelease.yaml: --model /models/Qwen4-35B-A3B-UD-Q4_K_XL-00001-of-00002.gguf, --alias qwen4-35b-a3b
- [step] Memory: requests 26Gi -> 28Gi, limits 32Gi -> 40Gi (2.25 GB larger core, engram pages count against the cgroup, #33970 cache-ram eviction risk); final values set from Phase 3 measurements
- [step] sure externalsecret.yaml OPENAI_MODEL -> qwen4-35b-a3b in the same commit (consistency; llama.cpp ignores the field)
- [step] Unchanged on purpose: image, ctx 32768, 2 slots, threads, reasoning off, no MTP, no mmproj, no sampling overrides - one variable per experiment
- [criterion] HelmRelease upgrade succeeds within the 10m timeout; /v1/models answers qwen4-35b-a3b with 2 slots; reasoning_content empty on a test prompt - observable: flux get hr, /props, one completion

### Phase 3 - bake-off and real-data validation on Qwen4

- [step] Same bakeoff.py run and the same multi-slot test as Phase 0
- [step] Watch memory during the runs: container_memory_working_set_bytes and page cache of the llama-cpp container vs the 40Gi limit; node apiserver p99 as in October
- [step] Real-data validation with tools/llm-bakeoff/realdata.py on the same read-only exports as October (paperless 15 latest documents, sure categorised transactions) - needs fresh owner approval (Q2); only aggregates recorded here
- [criterion] All results tabulated next to Phase 0 in this note - observable: table with decode, prefill, paperless/sure/tool scores, multi-slot result, peak memory

### Decision rule (proposed, owner ratifies - Q3)

- [rule] Disqualifying: tool-calling failure, invalid JSON on the paperless set, or any multi-slot output collapse. On a collapse - try the newest llama.cpp build or 1 slot as a separate owner decision before rejecting
- [rule] Qwen4 wins if decode and ~9k prefill are at most ~15% slower than the Phase 0 baseline AND real-data sure categorisation and paperless tag precision are equal or better
- [rule] Decode below 7 tok/s with clearly better quality -> owner decision; the lever then is UD-IQ4_XS (20.5 GB core, faster on a memory-bound CPU), measured as an extra variant only in that case
- [rule] Otherwise Qwen3.6 stays

### Phase 4 - cleanup commit

- [step] Qwen4 wins: remove the Qwen3.6 line from models.conf (Reloader restart, downloader prunes it); keep or trim the Phase 2 memory values per measurement
- [step] Qwen4 loses: revert the Phase 2 commit first (fast, files present), then remove the Qwen4 lines
- [criterion] /models holds only the winner, /v1/models answers its alias, the consumers work (open-webui chat round-trip, sure /v1/models with its key) - observable: ls /models, curl results

### Phase 5 - documentation

- [step] Record the measurements, the decision and the served pin here; close this item (done, or dropped with rationale) and merge it into a progress note per repo convention; cross-link [[local-ai-stack]]; update the k8s-workloads area reference if the served model is listed there

## Rollback

- [rollback] Before Phase 2: nothing to roll back, Qwen3.6 keeps serving
- [rollback] After Phase 2: git revert of the switch commit - Helm upgrade without download, minutes
- [rollback] After Phase 4 with Qwen4 kept: re-add the Qwen3.6 line via a ConfigMap-only commit first (download ~6 min at the measured ~65 MB/s), then switch back - never in one commit

## Out of scope (deliberate)

- [out-of-scope] Vision / mmproj for paperless OCR - OCR stays on Mistral; open Qwen4 vision hallucination report (#34457) and a default image-token cap that hurts dense-table OCR (#33969)
- [out-of-scope] Higher-precision engram via --ple, MTP speculative decoding (net loss on this CPU in October), contexts beyond 32768
- [out-of-scope] Server-side sampling defaults (Qwen non-thinking recommendation) - separate follow-up after the model decision, so the bake-off compares one variable
- [out-of-scope] llama.cpp image bumps - Renovate owns them; the image stays fixed during the measurement unless the multi-slot rule triggers
- [follow-up] Idle working set of 12.5 GiB shows the kernel reclaims the mmap-ed weights while idle, so the "always resident" decision of [[local-ai-stack]] does not hold in practice; first request after idle pays a reload from NVMe. Separate item (options - --load-mode mmap+mlock with matching limits, or accept)

## Open questions

- [question] Q1 - commits direct to main (as recent work) or via branch + PR?
- [question] Q2 - approve re-running the read-only paperless/sure real-data exports for Phase 3 (data passes through the laptop memory as in October)?
- [question] Q3 - ratify the decision rule thresholds (15% speed tolerance, quality equal or better, IQ4_XS only on demand)?

## Closure (2026-12-29)

- [decision] Dropped by the owner; Qwen3.6-35B-A3B UD-Q4_K_XL (alias qwen3.6-35b-a3b) stays the served chat model
- [observation] Executed before the drop: Phase 1 download (d85084b45), Phase 2 switch to Qwen4 (6aa3fe5fb), a Gemma 4 re-measure (ec8ca4f15, 5dbd23fd0), a targeted Qwen4 re-run (a6b52af9a) and a Q8_0 engram download for a --ple check (680c926c4)
- [gap] The bake-off measurements were not recorded in this note
- [observation] Reverted in two commits, following the rollback order of this plan: 71c4d672e switches back to Qwen3.6 with memory 26/32Gi and sure OPENAI_MODEL qwen3.6-35b-a3b (Helm upgrade, the Qwen3.6 file was still verified on the PVC); 713c01389 removes the candidate lines from models.conf (ConfigMap-only, the downloader prunes ~75 GB)
- [observation] Kept on purpose: the downloader basename/flat-storage change and the *.gguf_file prune glob from d85084b45/680c926c4 - generic, and needed to prune the engram table
- [follow-up] The idle mmap reclaim item under Out of scope is still open and independent of the model choice

## Related

- relates_to [[local-ai-stack]]
- relates_to [[k8s-workloads]]
- relates_to [[observability]]
- reference https://unsloth.ai/docs/models/qwen4
- reference https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF
- reference https://github.com/ggml-org/llama.cpp/pull/33626
- reference https://github.com/ggml-org/llama.cpp/issues/34920
