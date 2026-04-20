# Advanced Concurrency Patterns in Elixir

Materials for the *Advanced Concurrency Patterns in Elixir* training.

Across four blocks, we build a **web crawler** that grows from "many tasks and a shared mailbox" into a supervised, scalable, graceful-shutdown system, learning the concurrency patterns behind each step.

The crawler targets a self-contained local "wiki" of made-up information called **Hexapedia**, in [`hexapedia`](./hexapedia). Hexapedia has deliberately misbehaving endpoints (slow categories, flaky 503s, per-category 429s, robots-blocked pages) so every concurrency tool we teach has something real to bite into.

## Prerequisites

You'll have to have  **Elixir 1.18+** and **Erlang/OTP 27+** installed. Verify with:

```sh
mix --version
```

## Setup

```sh
# 1. Fetch both projects' deps
mix deps.get
cd hexapedia && mix deps.get && cd ..

# 2. Start Hexapedia in one terminal
cd hexapedia
mix run --no-halt
# -> "Hexapedia listening on http://localhost:4000"

# 3. In another terminal, smoke-test the crawler
mix crawl http://localhost:4000 --max-pages 30
```

If both commands finish cleanly you're ready.

## How the training day works

  * **Block 1**: Scaling Concurrency (Partitioning + Pooling)
  * **Block 2**: Complex Process Behavior with `gen_statem`  
  * **Block 3**: Bypassing Message Passing: Low-Level Primitives 
  * **Block 4**: Supervision Design & Graceful Shutdown      

Each block opens with ~15-20 min of conceptual setup, then ~55-60 min of hands-on exercises. The guides in `guides/` are the reference material for the learning part.

### Catching up

If you fall behind during an exercise, the `checkpoints/` directory has a fully-working crawler at the **end** of each block. To fast-forward to block N:

```sh
rm -rfv lib
cp -rv checkpoints/block{N}/lib .
```

That wipes your in-progress work in `lib/`, so save a copy first if you want to come back to it.

## Running things

| Command                                    | What it does                              |
| ------------------------------------------ | ----------------------------------------- |
| `cd hexapedia && mix run --no-halt`        | Start Hexapedia on `localhost:4000`       |
| `mix crawl URL`                            | Run a crawl                               |
| `mix crawler.bench --tasks 64 --ops 5000`  | Benchmark the dedup tracker               |
| `mix test`                                 | Run every block's tests                   |
| `mix test --only block2`                   | Only one block's tests                    |
| `mix test --exclude block3 --exclude block4` | Skip blocks you haven't built yet       |

## Hexapedia quick reference

Hexapedia has 10 categories, 30 articles each, deterministically
generated from a seed. Each category has a behavior profile.

Full details (including the env vars that tune it) live in
[`hexapedia/README.md`](hexapedia/README.md).

## Feedback and bug reports

If something is wrong with the materials during the training, flag it! This is likely not perfect 🙃
