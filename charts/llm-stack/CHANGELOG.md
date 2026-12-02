# llm-stack

## 3.1.0

### Minor Changes

- f732ea0: \* updated apisix (for it to report additional relevant LLM metrics)
  - added extra metric labels to prometheus metrics (so data can be sliced along feature and endpoint)
  - added protocol (http/https) to test scripts as vars (as I was commonly changing it in the file for dev/prod tests),
  - increased gateway timeout for non-reasoning requests (failed often during recent prompt optimization)
  - added traffic simulation script (to test basic charting)
  - stripping headers like username and feature id upstream using a plugin (so they can be read inside apisix but 3rd party upstream providers don't see them)

## 3.0.0

### Major Changes

- 87a235f: Improved the vllm deployment configs by
  - adding strategy options for limited compute resources (i.e. preventing deadlocks on limited gpus and memory for vllm)
  - adding a proper startupProbe
  - simplifying shared mem
  - adding node-local options for persistence

## 2.0.0

### Major Changes

- b76f6c1: Rewrote the routing generation logic of the LLM Stack to merge multiple routes for LLMs and embedding models into their respective openai-compatible uris.

## 1.1.0

### Minor Changes

- 7cbea02: Added the ai-loop-guard plugin for early detection of upstream LLMs getting stuck in a request.
  The plugin terminates such generation streams early and informs the client using `finish_reason=ai-loop-guard`
  in the final chunk.

## 1.0.2

### Patch Changes

- 7950530: Made the digest header for the apisix config update variable so that config updates are accepted by apisix

## 1.0.1

### Patch Changes

- cf0687f: change consumer usage limits key to camel case, increase default limit
- a2c4c95: llm-stack: /v1/models endpoint
