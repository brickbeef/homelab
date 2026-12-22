# Ollama model and the homelab-assistant Modelfile

Default base model: **`qwen2.5:7b`** (Qwen2.5 7B, Q4_K_M, about 4.7 GB download).

Why this one: it is a strong all-rounder for conversation, troubleshooting, career questions, coding and game-dev help,
and at 4-bit it fits the laptop RTX 4060 (8 GB VRAM) with room for an 8k-token context, so it runs fully on the GPU.
Bigger models (14B and up) spill into system RAM on 8 GB and get much slower.

The starter custom model **`homelab-assistant`** is built from `qwen2.5:7b` with a system prompt tuned for those uses.
Its Modelfile is [`ollama/Modelfile.homelab-assistant`](../ollama/Modelfile.homelab-assistant).

| Setting | Where |
| --- | --- |
| Base model | `ollama_default_model: qwen2.5:7b` in `ansible/inventory/group_vars/all/main.yml` |
| Custom model list | `ollama_custom_models` (same file), points at `ollama/Modelfile.homelab-assistant` |

## Windows (default: Ollama for Windows)

Ollama runs natively on Windows (`ollama_mode: windows_native`), so the Ansible `ollama` role does not run there.
Build the model once in PowerShell, from the repo folder:

```powershell
ollama pull qwen2.5:7b
ollama create homelab-assistant -f ollama\Modelfile.homelab-assistant
ollama run homelab-assistant
```

Check it is on the GPU: `ollama ps` should show `100% GPU` for the loaded model.

## Change or rebuild it

1. Edit `ollama/Modelfile.homelab-assistant`: the system prompt, `num_ctx`, `temperature`, or `FROM` for another base model.
2. Rebuild with the same `ollama create` command. It replaces the old `homelab-assistant`.
3. If you change `FROM`, run `ollama pull <new base model>` first.

To try a different base without touching the file: `ollama run qwen3:8b` or `ollama run llama3.1:8b`.

## Linux server (later, `ollama_mode: docker`)

The `ollama` role pulls `ollama_models` (the default model) and builds every entry in `ollama_custom_models`.
An entry can point at a Modelfile in the repo (`modelfile_file:`) or hold inline text (`modelfile:`).
If the Modelfile on the host differs from the repo, the role rebuilds the model on the next `make up`.
