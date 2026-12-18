# Backend — Motor de Áudio, FFmpeg e Exportação XML

Este diretório contém o motor local em Python que atua como *sidecar* da aplicação Flutter Desktop.

## Módulos

- `src/audio_engine/`: Extração de PCM via FFmpeg, geração de picos de waveform e detecção automática de silêncios.
- `src/media_processor/`: Inspeção de metadados (`ffprobe`) e geração de vídeos proxy de baixa qualidade para preview rápido.
- `src/xml_exporter/`: Geração de arquivos FCP7 XML (`xmeml`) compatíveis com Adobe Premiere Pro.
- `src/models/`: Modelos de dados alinhados a `shared/schemas/project.schema.json`.
- `src/main.py`: Ponto de entrada IPC (JSON-RPC via `stdin`/`stdout` ou servidor local).

## Setup Inicial

```bash
python -m venv .venv
# Windows: .venv\Scripts\activate
# macOS: source .venv/bin/activate
pip install -r requirements.txt
```
