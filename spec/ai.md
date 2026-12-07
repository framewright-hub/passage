# AI helper

Source of truth: `AIPrompts` in `Sources/PassageCore/AIPrompts.swift` (what is sent and how answers are read, every
platform), `AIClient` and `AIProvider` in `Sources/PassageApple/AIClient.swift` (the providers, keys and network calls
on Apple devices). Off until the student picks a provider in Settings. Android has no counterpart yet.

## What it does

| Feature | Sent | Answer |
|---|---|---|
| Ask Your Library | The system prompt `AIPrompts.ask`, the question and the passages search found for it, numbered: 8 with a remote model, 5 with a model on the device | Plain text that cites passages by number, `[2]` or `[1][3]`. `AIPrompts.cited` reads the numbers; the app shows those sources first |
| Fill with AI (literature matrix) | The system prompt `AIPrompts.matrix`, the paper's title and at most 14 of its text passages: the first 4, then the 10 with the most sample, method and result cue words (`AIPrompts.matrixPassages`) | JSON `{"sample", "method", "findings"}`; `AIPrompts.parseMatrix` keeps only those three strings. The row is marked as proposed by the AI helper until the student edits it |

Nothing else from the library is sent: no file names, notes, highlights, drafts or other papers.

## Providers

| Group | Providers | Mac | iPad |
|---|---|---|---|
| On the device | Apple Intelligence | yes | yes (iPadOS 26 with Apple Intelligence on) |
| On the device | Ollama, LM Studio | yes | no |
| A plan the student already has | Codex (ChatGPT), Claude Code | yes, through the student's own program | no |
| API key | OpenAI, Anthropic, DeepSeek, OpenRouter, Gemini, Groq, Mistral, a custom OpenAI-compatible server | yes | yes |

Keys live only in the Keychain (service `cloud.framewright.passage.ai`, one item per provider). They are never written to
settings, logs, the index or exports.

## Permission

App Store guideline 5.1.2(i). Before the first request to a provider that runs off the device, the app says what is
sent and to whom (`AIProvider.consentTitle` and `consentText`) and sends nothing until the student allows it. The answer
is kept per provider; a refusal leaves the request unsent with a status line. On-device providers ask nothing.

## History

Ask Your Library keeps the last 100 questions with their answers and sources so they can be read again. Both apps keep
them in their own settings (`ai.history` on the Mac, `mobile.ai.history` on the iPad). Deleting a question removes
it for good.

## Tests

`Apps/iPad/Tests/LibrarySmoke.swift` checks the passage choice, the prompt and the JSON reading without a network or a
key. A provider is tested by hand with Test the Connection; during development an OpenAI-compatible mock on
`127.0.0.1` stands in for a real one, so no key or paid request is needed.
