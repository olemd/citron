# Citron in a Podman (or Docker) container. bin/citron-container and
# bin/citron-container-bench run it with the GPU and model files mounted.
#
#   podman build -t citron .
#
# The build context must be the git checkout (including .git): submodules and
# the LangFix LFS weights are fetched inside the build when missing.

# sid (unstable) carries the newest Mesa, Vulkan loader and compilers; pass
# --build-arg DEBIAN=trixie (stable) or forky (testing) for a calmer base.
ARG DEBIAN=sid

FROM docker.io/library/debian:${DEBIAN} AS tools
RUN apt-get update && apt-get install -y --no-install-recommends \
      ca-certificates git git-lfs unzip \
      ruby ruby-dev rake cmake make gcc g++ libgomp1 \
      libvulkan-dev glslc spirv-tools \
    && rm -rf /var/lib/apt/lists/* \
    && git config --global --add safe.directory '*' \
    && git lfs install --skip-repo

# Fetch the submodules on their own so that commits which leave them alone
# reuse the compiled layers below.
FROM tools AS deps
WORKDIR /citron
COPY .git .git
COPY .gitmodules .
RUN git submodule update --init --depth 1 \
    && git -C deps/qwen4-langfix lfs pull --include=langfix_v4.pt \
    && rm -rf deps/*/.git

# Only the sources the compile reads, so Ruby and script changes skip it.
FROM tools AS build
WORKDIR /citron
COPY --from=deps /citron/deps deps
COPY Rakefile .
COPY ext ext
COPY src src
COPY shaders shaders
ARG JOBS
# The extension links llama.cpp statically, so its object tree is not needed at run time.
RUN rake \
    && rm -rf build/citron-native/llama build/citron-native/CMakeFiles

# llama-quantize prepares the Q8_0 DFlash2 drafter (see README). A separate,
# CPU-only static build keeps it out of the Citron compile's cache.
FROM tools AS quantize
WORKDIR /citron
COPY --from=deps /citron/deps deps
ARG JOBS
RUN cmake -S deps/llama.cpp -B build -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF \
      -DGGML_NATIVE=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
      -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_UI=OFF -DLLAMA_BUILD_APP=OFF \
    && cmake --build build --parallel ${JOBS:-$(nproc)} --target llama-quantize \
    && install -s build/bin/llama-quantize /usr/local/bin/

FROM docker.io/library/debian:${DEBIAN}
RUN apt-get update && apt-get install -y --no-install-recommends \
      ruby ruby-webrick libgomp1 libvulkan1 mesa-vulkan-drivers \
    && rm -rf /var/lib/apt/lists/*
# citron-bench reads llama.cpp's UTF-8 logs back; without a locale Ruby assumes US-ASCII.
ENV LANG=C.UTF-8
WORKDIR /citron
COPY --from=build /citron/build build
COPY --from=quantize /usr/local/bin/llama-quantize /usr/local/bin/
COPY bin bin
COPY lib lib
COPY examples examples
EXPOSE 8080
ENTRYPOINT ["/citron/bin/citron"]
CMD ["--help"]
