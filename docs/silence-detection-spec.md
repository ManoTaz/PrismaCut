# Especificação — Detecção Automática de Silêncios e Audiowaves

## 1. Pipeline de Extração de Áudio

1. O `ffmpeg-media-engineer` / `audio-silence-engineer` invoca o FFmpeg para extrair o áudio do arquivo importado diretamente em memória (ou cache temporário) como PCM `f32le` mono (para análise de silêncio) e por canal (para waveform estéreo/mono).
2. Exemplo conceitual de comando:
   ```bash
   ffmpeg -i input.mp4 -vn -ac 1 -ar 16000 -f f32le pipe:1
   ```

## 2. Parâmetros de Corte Automático de Silêncios

A função principal do aplicativo deve expor parâmetros claros e previsíveis ao usuário:

- **Threshold (`threshold_db`)**: Limite em dBFS abaixo do qual o áudio é considerado silêncio (ex.: `-40.0 dB`, ajustável de `-60 dB` a `-10 dB`).
- **VAD — Voice Activity Detection (`use_vad`, `vad_aggressiveness`)**: Filtro inteligente de detecção de voz (ex.: `silero-vad` via ONNX Runtime ou `webrtcvad`) para distinguir fala real de ruído de fundo constante (ventilador, ar-condicionado, chiado), evitando falsos positivos/negativos.
- **Duração Mínima de Silêncio (`min_silence_ms`)**: Tempo mínimo contínuo abaixo do threshold para gerar um corte (ex.: `400 ms` a `1000 ms`), evitando picotar respirações curtas ou pausas naturais.
- **Margem / Padding (`padding_before_ms`, `padding_after_ms`)**: Folga mantida antes do início da fala e após o fim da fala (ex.: `100 ms` antes, `150 ms` depois) para evitar cortes secos.
- **Modo de Aplicação**:
  - *Ripple Delete* (padrão): Remove os trechos silenciosos e aproxima os clipes falados na timeline.
  - *Apenas Marcar / Dividir*: Mantém os trechos na timeline já cortados para revisão manual.

## 3. Geração de Audiowaves (Estilo Premiere)

- Para renderização fluida a 60+ fps na timeline do Flutter, o backend pré-computa pares `(min, max)` em janelas de amostras (ex.: 256 amostras por bin em 48kHz ≈ 187 picos/segundo).
- A UI recebe um array compacto de picos (ex.: `Int8` ou `Float32` normalizado entre `-1.0` e `1.0`) e faz downsampling rápido conforme o nível de zoom atual da timeline.
