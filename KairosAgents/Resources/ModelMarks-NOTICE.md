# Model provider marks

`Assets.xcassets/model-<key>.imageset` (claude, cohere, deepseek, fireworks, gemini, grok, groq, huggingface, kimi,
lmstudio, meta, microsoft, minimax, mistral, nvidia, ollama, openai, openrouter, perplexity, qwen, together, zhipu) hold
single-colour SVGs (`fill="currentColor"`) copied from the npm package `@lobehub/icons-static-svg` 1.95.0
(https://github.com/lobehub/lobe-icons), MIT License, Copyright (c) LobeHub; only the `width`/`height`/`style`
attributes were changed for the asset catalog. They are the same files the desktop app ships (jarvis-app
`static/img/model-marks/`). Which mark a model gets follows the desktop (`core/model_marks.py`,
`static/js/notchModelMarks.js`); on the phone it is `Design/ModelLogo.swift`.

Trademarks: each mark is a trademark of its owner. They are shown only to identify which provider's model a row refers
to. Whether they stay in a distributed build is the repository owner's call under each brand's guidelines.
