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

## Follow-ups

- [follow-up] sure multi-turn chat re-processes ~8k tokens per turn - hybrid (Gated DeltaNet) prefix reuse needs checkpoints; open upstream bugs #24055 (Qwen3.6 checkpoints invalidated) and #32568 (parallel slots miss the shared-system-prompt checkpoint, fix PR #34490 open). Next step: one diagnostic session with -lv 4 and timings.cache_n per turn before any flag change; --cache-reuse is not usable for hybrid models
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
