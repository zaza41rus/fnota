# Native dependencies and model provenance

- sherpa-onnx v2.0.3 GigaAM preview, built from [revision 411c7c3](https://github.com/ai-babai/sherpa-onnx/tree/411c7c3ed6232348add92537fdfd61f7f5b6588d) for macOS arm64, Apache-2.0.
- ONNX Runtime 1.28.2, native macOS arm64, MIT; license included.
- GigaAM-v4 CTC and RNNT weights by [Salute Developers](https://github.com/salute-developers/GigaAM), MIT. Downloaded separately as pinned INT8 ONNX exports by [Altushkins](https://huggingface.co/Altushkins/GigaAM-v4-onnx/tree/87a0325922b703c1ab54bea525163f90880d3358) and [ai-babai](https://huggingface.co/ai-babai/gigaam-v4-onnx/tree/00936113c4ccdb679da0212ebdef8e52b73aac48).
- CTranslate2 4.8.3, MIT. Native arm64 library; no Python interpreter is bundled or used at runtime.
- SentencePiece 0.2.1, Apache-2.0; native static library.
- GigaAM v3 E2E CTC INT8, third-party sherpa-onnx-compatible export by Smirnov75, MIT according to pinned model card. Revision 6888903da215c7735f51101d939f3bfa679fb2b8; model SHA-256 0aacb41f70f0f5aaac4b45dd430337b9e16b180f22c72af04db8516e7609c3c0; tokens SHA-256 f8eb9b115e2748db9c40a5897cae11dd0678cc0b40fd7e25f8c43b3bf28715e4. Model card included.
- English-to-Russian: existing Argos-compatible en_ru 1.9 package, CTranslate2 model and SentencePiece tokenizer only. Model weights are downloaded separately. Original model README, metadata and dataset credits are preserved with each installed translation model in Application Support/UniversalMac/Models/Translation. No Stanza runtime or Handy resources are bundled.

Runtime inference is local. No account, paid API, Python process or HTTP translation service is required by this app.
- Whisper Tiny multilingual: OpenAI Whisper MIT weights, sherpa-onnx-compatible INT8 export by csukuangfj (Hugging Face revision 65176e2deb88badc814a94058666cadccc29b61c). Downloaded separately; license in Licenses/Whisper-MIT.txt.
- Argos language models are downloaded from the official Argos package index. Individual package README/metadata are preserved with installed models; their model/data credits may differ. Both SentencePiece and native subword-nmt BPE tokenization are supported. No Python/Moses/Stanza runtime is bundled.
- RuSwitcher v3.5.0 (build 62), Rashns, MIT. The keyboard monitor, layout mapping, word detection and typing engine are adapted from [commit c32a3b9](https://github.com/rashn/RuSwitcher/tree/c32a3b98fb73d11dd9c4d43879f8868cbbd2e1c2). License in Licenses/RuSwitcher-MIT.txt. fnota supplies its own settings, implements Esc for undo, and uses local macOS dictionaries without upstream's optional dictionary downloads.

- T-one is copyright 2025 T-Software DC, licensed under Apache-2.0. See Licenses/T-one.txt and the [model source](https://huggingface.co/t-tech/T-one).
- Parakeet Ultra is [Moondream's fine-tune](https://huggingface.co/moondream/parakeet-ultra) of [NVIDIA Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3), licensed under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). fnota downloads the [INT8 ONNX export for sherpa-onnx](https://huggingface.co/csukuangfj/sherpa-onnx-nemo-parakeet-tdt-0.6b-ultra-int8/tree/402e1190ce85b9793118ee223db21fb0d12f52db) by csukuangfj.
