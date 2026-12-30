---
title: llama-cpp-cpu-tuning
type: progress-note
permalink: docs/progress/llama-cpp-cpu-tuning
status: done
priority: medium
topic: Hardware tuning of the CPU-only ai/llama-cpp server (Qwen3.6-35B-A3B UD-Q4_K_XL)
  on the i7-10700T - threads, weight loading, prompt cache and sampling defaults
related_areas:
- k8s-workloads
- observability
tags:
- ai
- llama-cpp
- qwen3
- performance
---

# llama-cpp-cpu-tuning

Review of the ai/llama-cpp settings against current best practice, measured on the live node 2026-12-30. Follows [[local-ai-stack]] and the dropped [[qwen4-model-upgrade]]; closes the idle-mmap-reclaim follow-up of the latter.

## Metadata (observation-form)

- [topic] CPU tuning of ai/llama-cpp - threads, load mode, prompt cache, sampling
- [status] done 2026-12-30 - commit 6f3d3d022 live and verified; the sure prompt-cache item stays open (see Follow-ups)
- [created] 2026-12-30
- [area] k8s-workloads (ai/llama-cpp), observability

## Findings before the change

- [observation] With load-mode auto (mmap) the pod held 12.7 GB anon and only 1.3 GB file-backed. On AVX2 only Q4_0/Q4_K/IQ4_NL/MXFP4 are repacked (copied to anonymous memory); the Q5_K/Q6_K/Q8_0 tensors of UD-Q4_K_XL (~10 GB) stay mmap-backed and the page cache evicted them while idle - first request after idle re-read them from NVMe
- [observation] RLIMIT_MEMLOCK in the container is 8 MiB, so --load-mode mlock is not an option
- [observation] Server sampling defaults (temp 0.8, top_k 40, top_p 0.95, min_p 0.05) did not match the Qwen3.6 instruct recommendation (temp 0.7, top_p 0.8, top_k 20, min_p 0, presence_penalty 1.5) - https://huggingface.co/Qwen/Qwen3.6-35B-A3B
- [observation] THP is madvise; CPU runs ~2.3-2.7 GHz under load (35 W T-series); backend libggml-cpu-haswell
- [observation] Organic usage is near zero (current pod: 0 tokens in 12 h); last week's traffic was bake-off only

## llama-bench (2026-12-30, in the live pod, b13258, -fa on)

Caveat: the bench ran beside the idle server, the pod hit its 32Gi limit and refaulted file pages (~40 MB/s, memory PSI ~0.02) - absolute numbers slightly pessimistic, relative ranking valid.

| threads | ubatch | pp1024 | pp2048 | tg64 |
|---|---|---|---|---|
| 6 | - | - | - | 6.14 |
| 8 | 512 | 34.25 | - | 7.95 |
| 8 | 1024 | 39.07 | - | - |
| 10 | 1024 / 2048 | - | 36.57 / 37.67 | 8.69 |
| 12 | 512 | 43.07 | - | 9.07 |
| 12 | 1024 / 2048 | 43.19 | 42.41 / 42.54 | - |
| 14 | 1024 / 2048 | - | 44.79 / 44.63 | - |
| 16 | 512 / 1024 | 38.31 / 42.59 | - | - |

- [measured] 12 threads beat 8: decode +14%, prefill +25%; 16 regresses; ubatch above 512 adds nothing at 12 threads; 14 threads adds ~5% prefill only
- [finding] The old manifest comment (decode memory-bound, SMT siblings add nothing) was wrong on this 35 W CPU - it is compute-bound

## Change (commit 6f3d3d022, kubernetes/apps/ai/llama-cpp/app/helmrelease.yaml)

- [decision] LLAMA_ARG_THREADS 8 -> 12 (also used for prompt processing)
- [decision] LLAMA_ARG_LOAD_MODE none - weights read into anonymous memory, no swap on the node, so they stay resident
- [decision] LLAMA_ARG_CACHE_RAM 4096 (default 8192) so weights + KV + prompt cache fit the 32Gi limit
- [decision] Sampling defaults temp 0.7, top_p 0.8, top_k 20, min_p 0 for clients that send none; presence_penalty deliberately left at 0 to protect paperless JSON output
- [decision] memory request 26Gi -> 28Gi, limit 32Gi unchanged, CPU request 6 unchanged
- [decision] Not changed: ubatch, ctx 32768, 2 slots, KV type f16 (hybrid model, KV already small), image (Renovate), quant

## Verification after rollout

- [verified] Startup 23 s (load-mode none), n_threads 12, n_slots 2, n_ctx_slot 16384
- [verified] Pod memory anon 23.25 GB, file-backed 55 MB - model fully resident
- [verified] /props: temperature 0.7, top_k 20, top_p 0.8, min_p 0, presence_penalty 0
- [measured] Server: Hungarian 256-token answer at 8.25 tok/s decode (October server baseline 7.2-7.8); 5912-token prompt prefill 38.6 tok/s (October ~36 on a ~9k prompt - not like-for-like)
- [measured] apiserver p99 max 24 ms over the 10 min load window (October 4-14 ms) - control plane unaffected in practice

## Consumer review: sure and paperless-gpt (2026-12-30)

Follow-on review of the two API consumers after the tuning; nothing was changed - every proposal below was measured and withdrawn.

### Prompt-cache mechanics on the hybrid model (server-context.cpp, b13258)

- [fact] Reuse needs a byte-identical prefix plus a context checkpoint at or before the divergence point; checkpoints are made at the start of the last user message, at prompt_end - min(n_batch, 4 + n_ubatch) and at prompt_end - 4; up to 32 per slot, kept across requests while they lie inside the matched prefix
- [measured] Synthetic probe, ~4.5k-token document, second request: instructions before the document 4547 tokens re-processed; document first 506; document in its own message 32
- [measured] sure-shaped multi-turn (~6k-token system prompt + tools): same turn again 43 tokens, next turn in sure's replay format 226 tokens - the server reuses fine; sure's remaining cost is client-side (live balances and unordered lists in the system prompt, upstream sure #6767 / PR #6768, replay mismatch #4121 / PR #6201)
- [fact] sure preview features (14 extra tools) are a per-user opt-in and already off

### paperless-gpt A/B on real documents

- [fact] paperless-gpt v0.31.0 sends one call per field (title, tags, correspondent, type, date), each a single user message with the whole document after the field's instructions; TOKEN_LIMIT truncates per call, so the document prefix differs per field
- [method] 10 documents processed Jul-Oct 2026, stratified 0.7-16.6 kB; reference = the current (owner-reviewed) metadata - the audit log shows owner corrections on 93 of 124 candidates; live templates vs content-first copies (document first, trunc 12000 bytes, TOKEN_LIMIT 0, title Today filled); exact paperless-gpt inputs replayed (tiktoken o200k truncation, list handling, real correspondent blacklist)

| field (matches of 10) | live templates | content first | value written at the time |
|---|---|---|---|
| title (exact) | 1 | 1 | 4 |
| tags (exact set; Jaccard) | 2; 0.61 | 1; 0.55 | - |
| correspondent | 6 | 5 | 5 |
| document type | 9 | 10 | 9 |
| created date | 10 | 10 | 3 |

- [measured] Where the variants differed, titles and tags were better with the live layout on 4 documents and never better with content first (content first dropped the sole-proprietor distinction and a second person); document type was better once with content first
- [measured] Prefill time for the 10 documents: live 3933 s, content first 3879 s at ubatch 512; estimated 1862 s (-53%) at ubatch 1024
- [decision] Keep the live templates, TOKEN_LIMIT 5000 and ubatch 512 - on this 3B-active model reading the rules before the document is worth more than halving a low-volume batch job (~35 documents a month)
- [finding] Filling Today in the title template is harmful: its rule "date: issue date, fallback Today" made the model put the processing date into a title; today it renders "<no value>", which behaves correctly - leave it, or drop the fallback text
- [measured] llama-cpp memory peaked at 28.0 GB during 6-8k-token prompts (limit 34.4 GB) - no change needed

### Template-quality observations (not changed)

- [observation] Both layouts add the owner's person tag to ordinary invoices (6 of 10) where the reviewed tags omit it
- [observation] Tax-authority documents got the employer or payroll provider as correspondent (2 of 10)
- [observation] Generated titles rarely match the owner's style (1 of 10 exact) - mostly the subject of the document is missing
- [observation] 12 documents added Nov-Dec carry only the Inbox tag and wait for the manual AI trigger; 43 documents from 2026-10-15 have empty content and no correspondent

## Follow-ups

- [follow-up] sure: server-side reuse verified on b13258 (see Consumer review); the remaining per-turn cost is in sure itself - watch upstream sure PR #6768 (stable system prompt) and PR #6201 (replay format) and re-measure after a sure upgrade that contains them
- [follow-up] Optional, only if paperless speed matters: a shared-rules layout (all field rules + sorted lists, then the document, then a one-line field task) keeps rules before the document and still allows reuse - needs its own A/B
- [follow-up] Optional: threads-batch 14 (+5% prefill) - marginal, only if prefill becomes the bottleneck
- [follow-up] Optional experiment: a quant with Q4_K-only experts would make ~85-90% of weights repackable on AVX2 (UD-Q4_K_XL ~53%, MXFP4_MOE ~51%) - speed gain unmeasured, would be a bake-off
- [follow-up] Optional: re-run tools/llm-bakeoff/bakeoff.py to confirm quality under the new sampling defaults (consumers sending their own temperature are unaffected)

## Related

- relates_to [[local-ai-stack]]
- relates_to [[qwen4-model-upgrade]]
- relates_to [[k8s-workloads]]
- reference https://huggingface.co/Qwen/Qwen3.6-35B-A3B
- reference https://github.com/ggml-org/llama.cpp/issues/24055
- reference https://github.com/ggml-org/llama.cpp/issues/32568
