# Benchmark results v1

A snapshot records one benchmark run on one machine. Keep session logs,
tool calls and costs separate. The [v1 schema](../schemas/benchmark-result.v1.schema.json)
requires every field shown below and rejects extra fields in every object.

## Example from [issue 74](https://github.com/canoo/agent-nexus/issues/74)

```json
{
  "schema_version": 1,
  "nexus_version": "0.3.5",
  "submitted_at": "2026-04-28T00:00:00Z",
  "hardware": {
    "gpu_model": "RTX 4070",
    "vram_gb": 12,
    "cpu": "AMD Ryzen 9 7900X",
    "ram_gb": 64,
    "os": "linux",
    "arch": "amd64"
  },
  "results": [
    {
      "model": "qwen2.5-coder:1.5b",
      "task": "commit-msg",
      "tokens_per_second": 143.2,
      "time_to_first_token_ms": 210,
      "total_duration_ms": 1840,
      "prompt_tokens": 312,
      "completion_tokens": 28,
      "passed_quality_check": true
    }
  ]
}
```

## Reading a snapshot

- `schema_version` selects the contract. Version 1 requires the integer `1`.
  Incompatible changes require a new schema version. Adding a field breaks
  compatibility because v1 rejects unknown properties.
- `nexus_version` identifies the NEXUS release that produced the snapshot.
- `submitted_at` records submission time as an RFC 3339 timestamp with a UTC
  designator or numeric offset. Enable `date-time` format validation when
  using a JSON Schema Draft 2020-12 validator.
- `hardware` describes the machine. `gpu_model` and `cpu` name the processors,
  while `os` and `arch` identify the operating system and CPU architecture.
  Report dedicated GPU memory in `vram_gb` and system memory in `ram_gb`,
  both in whole gigabytes. Use zero for a GPU with no dedicated memory.
- `results` contains at least one entry. Each pairs a `model` identifier
  with a benchmark `task` identifier and the measurements below.

All strings must be nonempty. Measurements and capacities cannot be negative.

| Result field | Meaning |
| --- | --- |
| `tokens_per_second` | Generation throughput in tokens per second, including fractions |
| `time_to_first_token_ms` | Whole milliseconds from request start to the first output token |
| `total_duration_ms` | Whole milliseconds from request start to completion |
| `prompt_tokens` | Input token count |
| `completion_tokens` | Generated token count |
| `passed_quality_check` | `true` if the output passed the task's check, `false` if it failed |
