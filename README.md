**For ports to other hardware, see the [wiki](https://github.com/kazuho/citron/wiki). The MacOS port is in the [macOS branch](https://github.com/kazuho/citron/tree/macOS).**

# Citron

Citron is a Ruby inference engine designed for long contexts and agentic work on a single Radeon RX 7900 XTX. It targets Qwen4-35B-A3B in the GSQ-RCO-IQ3_XXS quantization and defaults to a **256K-token context** (262,144 tokens shared by the prompt and response). Other RDNA3 cards are supported, provided that they have enough memory.

At commit `595609a`, Citron achieved the following throughput (tokens/s) with 65,024-token prompts in its default 256K window.

| Workload | Prefill | Decode | Prefill (DFlash2) | Decode (DFlash2) |
| --- | ---: | ---: | ---: | ---: |
| English | 4,568.3 | 178.02 | 4,565.9 | 232.34 |
| Python | 4,571.2 | 170.48 | 4,567.3 | 304.16 |

[Benchmark details, near-full-window results, comparisons with llama.cpp and Strata, and reproduction commands](benchmark.md)

## Build

Install Ruby and its development headers, Rake, CMake, GNU Make, C and C++ compilers with OpenMP, Vulkan headers and loader, `glslc`, SPIR-V Tools, Git LFS, and `unzip`. The chat UI also requires the Ruby `webrick` gem. To run `rake test` with Minitest 6, first run `gem install minitest minitest-mock webrick`. Minitest 5 includes `minitest/mock`.

From the checkout, build Citron with the following commands:

```sh
git submodule update --init
rake
```

We recommend using the GSQ-RCO models from [ISTA-DASLab](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF). Save them with the names below:

| Download | Save as |
| --- | --- |
| [IQ3_XXS model (15.5 GB)](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/resolve/main/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf) | `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf` |
| [Shared Q8_0 n-gram table (21.8 GB)](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/resolve/main/ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf) | `Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00002-of-00002.gguf` |

Citron also supports [Unsloth's UD-IQ4_XS or UD-Q4_K_M files](https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF).

## Using Citron

Start the OpenAI-compatible endpoint at `http://127.0.0.1:8080/v1`. Pass the first shard with `--model`; Citron finds the second shard in the same directory.

```sh
bin/citron --listen --model /path/to/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
```

Use that base URL in your client. Get the model ID from `GET /v1/models` and send messages to `POST /v1/chat/completions`. For browser access, open the [bundled chat UI](http://127.0.0.1:8080/).

To listen on another port, use `--listen 9000`. A port alone binds to loopback. Use `--listen HOST:PORT` to choose an address. The API accepts requests without authentication.

Reasoning defaults to `high`. Use `--reasoning off|low|high|xhigh` to change it. Both decoders use the [sampling defaults recommended by Unsloth](https://unsloth.ai/docs/jp/moderu/qwen4), including temperature 1.0 with reasoning on and 0.7 with reasoning off. See `bin/citron --help` for all options.

Alternatively, download both files into the Hugging Face cache with the `hf` CLI:

```sh
hf download ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf ngram/Qwen4-35B-A3B-ngram-Q8_0.gguf
```

The n-gram table keeps its own name in an `ngram/` folder there, so pass it to Citron with `--shard` (`bin/citron-container` finds both files and does this for you).

### DFlash2 Drafter

For speculative decoding, download gufo-org’s BF16 GGUF conversion of RadixArk’s Qwen4-35B-A3B drafter. [Download the BF16 GGUF](https://huggingface.co/gufo-org/Qwen4-35B-A3B-DFlash2-GGUF/resolve/66d7eb473e4a26ce6331e7cf78a2551b439e341a/Qwen4-35B-A3B-DFlash2-BF16.gguf) · [Original RadixArk checkpoint](https://huggingface.co/RadixArk/Qwen4-35B-A3B-Dflash2)

From the download directory, use llama.cpp’s `llama-quantize` to convert the drafter to Q8_0 while keeping its selector tables in BF16.

```sh
draft_gguf="$PWD/Qwen4-35B-A3B-DFlash2-Q8_0.gguf"
llama-quantize --tensor-type 'selector_.*=bf16' Qwen4-35B-A3B-DFlash2-BF16.gguf "$draft_gguf" q8_0
```

Add `--draft "$draft_gguf"` to the `bin/citron` command to enable DFlash2.

### Images

To accept images, download the [vision projector (903 MB)](https://huggingface.co/ISTA-DASLab/Qwen4-35B-A3B-GSQ-RCO-GGUF/resolve/main/mmproj-Qwen4-35B-A3B-BF16.gguf) and pass its path with `--mmproj /path/to/mmproj-Qwen4-35B-A3B-BF16.gguf`. Chat messages can then include images as `image_url` parts with base64 data URLs. Citron encodes each image on the CPU with llama.cpp’s mtmd, which maps the projector (about 0.9 GB) from the file, so the system can reclaim its pages between images.

### Building with Podman

The `Containerfile` builds Citron on Debian sid (unstable) by default, for the newest Mesa and Vulkan libraries, and needs only Podman on the host (and curl, for the benchmark prompts). Build from the git checkout; the build fetches the submodules, the LangFix weights and the chat UI when they are missing.

```sh
podman build -t citron .
```

`bin/citron-container` starts the server in that image. Without `--model`, it uses the IQ3_XXS model and n-gram table from the Hugging Face cache (see the `hf download` command above) and passes `--shard` for you. It mounts the GPU and each model file read-only at its host path. It publishes the API on `127.0.0.1:8080`, because the API has no authentication. Use `--listen [HOST:]PORT` to choose another address, such as `--listen 0.0.0.0:8080` to accept connections from other machines on a trusted network. Use `-d` to run in the background, and any other `bin/citron` option as usual.

```sh
bin/citron-container -d
podman logs -f citron
podman stop citron
```

`bin/citron-container-bench` runs `bin/citron-bench` in the image and exits when it finishes. It defaults to the `ordinary` mode with the README's frozen `python` prompt, which it downloads and formats on first use. Pass `dflash` (see below for the drafter) or other `citron-bench` options as usual. The container supports only the `ordinary` and `dflash` modes. `--label` output goes to `build/iterate/` in the checkout.

```sh
bin/citron-container-bench
bin/citron-container-bench dflash --prompt english --label iq3-english-dflash
```

For DFlash2, download the drafter as above and convert it with the `llama-quantize` included in the image. Both scripts look for the result at `build/iterate/draft-q8.gguf`. `bin/citron-container` uses it whenever it is present (`--no-draft` to disable) and says so when it is missing, and `bin/citron-container-bench dflash` needs no `--draft`.

```sh
hf download gufo-org/Qwen4-35B-A3B-DFlash2-GGUF Qwen4-35B-A3B-DFlash2-BF16.gguf --revision 66d7eb473e4a26ce6331e7cf78a2551b439e341a
hub=~/.cache/huggingface/hub
bf16=$hub/models--gufo-org--Qwen4-35B-A3B-DFlash2-GGUF/snapshots/66d7eb473e4a26ce6331e7cf78a2551b439e341a/Qwen4-35B-A3B-DFlash2-BF16.gguf
mkdir -p build/iterate
podman run --rm --security-opt label=disable -v "$hub:$hub:ro" -v "$PWD/build/iterate:/out" \
  --entrypoint llama-quantize citron --tensor-type 'selector_.*=bf16' "$bf16" /out/draft-q8.gguf q8_0
```

Both scripts use `--device /dev/dri`, `--group-add keep-groups` (to keep your `render` and `video` groups with rootless Podman) and `--security-opt label=disable` (so SELinux hosts need no relabeling). Set `CITRON_IMAGE` to use another image and `CITRON_PODMAN_ARGS` to add `podman run` arguments. The image uses Debian's Mesa RADV driver, whose version may differ from the one behind the published benchmarks. If sid breaks the build, use stable with `podman build --build-arg DEBIAN=trixie -t citron .`

#### Example: Podman on a Ryzen 5 3600X with an RX 7900 XTX

At commit `12eb86a`, `bin/citron-container-bench` gave the following medians of three runs (tokens/s) with the frozen 65,024-token prompts in the default 256K window.

| Workload | Prefill | Decode | Prefill (DFlash2) | Decode (DFlash2) | DFlash2 tokens/round |
| --- | ---: | ---: | ---: | ---: | ---: |
| English | 4,729.9 | 193.00 | 4,730.7 | 242.83 | 2.41 |
| Python | 4,730.8 | 163.73 | 4,732.6 | 315.03 | 3.59 |

- Host: AMD Ryzen 5 3600X (6 cores, 12 threads), 64 GB RAM, Debian 13 with kernel 7.2.12, rootless Podman 5.4.2 (netavark, pasta, cgroup v2).
- GPU: Radeon RX 7900 XTX (24 GiB, VBIOS 113-31XFSHBS1-L03) on PCIe 4.0 x16, default power profile.
- Image: Debian sid with Mesa 26.3.2 (RADV), Vulkan loader 1.4.363, Ruby 3.3.14 and GCC 16.2.
- Workload: Strata's trial-zero `english` and `python` prompts, a 262,144-token context, greedy decoding, 256 output tokens and the automatic prefill batch of 4,096. The ordinary target allocated 16.47 GiB of device arenas, including 13.06 GiB of weights.
- DFlash2: the Q8_0 drafter with BF16 selector tables converted in the container as above, with the default adaptive verification.
- Runs: three rounds of English ordinary, English DFlash2, Python ordinary and Python DFlash2, one process each. Prefill varied by less than 0.5%. Ordinary decode ranged from 166.1 to 195.0 (English) and 163.6 to 177.7 (Python), and DFlash2 decode from 237.7 to 246.9 and 296.3 to 326.1.

```sh
for run in 1 2 3; do
  for prompt in english python; do
    bin/citron-container-bench ordinary --prompt $prompt --context-size 262144 --label podman-$prompt-ordinary-$run
    bin/citron-container-bench dflash --prompt $prompt --context-size 262144 --label podman-$prompt-dflash-$run
  done
done
```

### Fixing Language Mixtures

Use `--langfix` to reduce unintended language switching in the answer. Citron skips the correction inside `<think>…</think>`. [Qwen4 LangFix](https://github.com/yi-sudo/qwen4-langfix)

### Raising the Reasoning Temperature
[@raspy135 reported](https://x.com/raspy135/status/2129447779777015836) that a higher temperature during reasoning improved Qwen4’s scores on GPQA Diamond and AIME 2024. Try `--reasoning-temperature 0.9 --temperature 0.6`.

### Three-pass Adapter

Download Jason Titus’s [three-pass adapter](https://huggingface.co/sliderforthewin/Looped-Qwen4-35B-A3B/resolve/1574631bdf25566d969a65292cc41234da4228c8/mlx/default_t3/loop_adapter_mlx.safetensors) and pass its path with `--looped /path/to/loop_adapter_mlx.safetensors`. Add `--draft "$draft_gguf"` to use DFlash2 with the three-pass target.

### Command-line Mode

Without `--listen`, Citron reads a prompt from stdin and writes its response to stdout.

```sh
echo 'What is the purpose of HTTP caching?' | bin/citron --model /path/to/Qwen4-35B-A3B-GSQ-RCO-IQ3_XXS-00001-of-00002.gguf
```

## Frequently Asked Questions

### Any plan to support other models or video cards?

No. But you can fork the repository and have an AI agent adjust the code. Forks are listed on the [wiki](https://github.com/kazuho/citron/wiki).

Citron takes a minimalist approach. It is easy for the agents to vibe code support for new models or GLSL shaders optimized for each deployment.
