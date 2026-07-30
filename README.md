# StrangerAgent

StrangerAgent is an open-source AI-powered Android assistant built with Flutter. It uses AI APIs (OpenAI-compatible) and native Android Accessibility Services to understand your screen, control apps, and execute tasks through natural language voice or text commands.

## Features

- **Voice Control**: Talk to your phone naturally. Tap the mic and speak your commands.
- **Realistic Voice**: Use Gemini API for ultra-realistic voice output. Choose between Male and Female voice.
- **Screen Reading**: Parses the Android UI tree to understand what's on your screen.
- **Automation**: Tap, scroll, type, and navigate apps automatically based on your instructions.
- **Remote Access**: Control your phone from anywhere via Telegram bot integration.
- **Multi-Provider**: Works with DeepSeek, OpenRouter, Groq, NVIDIA NIM, Ollama, or any OpenAI-compatible API.
- **Floating Assistant**: Minimizes to a floating bubble for multitasking.
- **Theme Support**: Beautiful light and dark themes with Material 3 design.

## How to Use

### Step 1: Get an API Key
The app needs an AI "brain" to work. Get a free API key from:
- [OpenRouter.ai](https://openrouter.ai/) - Free models available
- Or use DeepSeek, Groq, or any OpenAI-compatible provider

### Step 2: Install the App
Download the latest APK from the [Releases Page](https://github.com/orailnoor/stranger-agent/releases).

Choose `app-universal-release.apk` when available. It supports ARM64, 32-bit ARM, and x86_64 devices.

### Step 3: Configure in Settings
1. Open the app and go to **Settings**
2. Add your **API Key** and select your provider
3. (Optional) Add your **Gemini API Key** in Voice Settings for realistic voice
4. Choose your preferred **Voice Gender** (Male/Female)

### Step 4: Enable Accessibility
1. Go to Android **Settings > Accessibility**
2. Find and enable **StrangerAgent Screen Control**
3. Grant the required permissions

### Step 5: Start Using
- **Text**: Type your command in the chat bar
- **Voice**: Tap the microphone button and speak naturally
- **Agent Mode**: Switch to "Agent" mode for phone automation tasks
- **Chat Mode**: Switch to "Chat" mode for general conversation

## Voice Commands (Examples)

- "Open YouTube and search for cats"
- "Call Mom"
- "Send a WhatsApp message to John saying I'll be late"
- "Set volume to 80%"
- "What's on my screen?"
- "Set an alarm for 7 AM"
- "Write a professional email about project update"

## Voice Settings

The app supports **realistic voice output** using Gemini API:
1. Get a free API key from [aistudio.google.com](https://aistudio.google.com/)
2. Go to **Settings > Voice Settings**
3. Paste your Gemini API key
4. Choose **Female** or **Male** voice

Without Gemini key, the system TTS is used as fallback.

## Telegram Integration

To enable remote access:
1. Create a bot via [BotFather](https://t.me/BotFather) on Telegram
2. Copy the bot token
3. Go to **Settings > Telegram Remote Access**
4. Paste the token and enable the toggle
5. Now you can control your phone from anywhere via Telegram chat

## Supported AI Providers

| Provider | Base URL | Free Tier |
|----------|----------|-----------|
| DeepSeek | https://api.deepseek.com | No |
| OpenRouter | https://openrouter.ai/api/v1 | Yes (with free models) |
| Groq | https://api.groq.com/openai/v1 | Yes (limited) |
| NVIDIA NIM | https://integrate.api.nvidia.com/v1 | Yes (free models) |
| Ollama Cloud | https://ollama.com/v1 | Yes |
| Local (LM Studio) | http://192.168.1.X:8080/v1 | Yes (local) |

## Requirements

- Android 8.0 (API 26) or newer
- 200MB+ free storage
- Internet connection for AI API calls

## Architecture

The system operates on a continuous feedback loop:
1. User issues a command (voice, text, or Telegram)
2. The agent captures the current screen hierarchy
3. Layout data is sent to the AI alongside task context
4. AI determines the next optimal action
5. Native Android layer executes the action
6. Loop repeats until task is complete

## License

This project is open-source and available for modification under the MIT License.

## Links

- GitHub: https://github.com/orailnoor/stranger-agent
- YouTube: https://www.youtube.com/@orailnoor
