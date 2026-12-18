# Equipe de Agentes — Editor de Cortes

Este documento descreve os agentes especializados configurados para o desenvolvimento do **Editor de Cortes**, suas responsabilidades e limites de atuação.

## Papéis da Equipe

### 1. `architect` — Arquiteto de Software & Integração
- **Escopo**: `docs/`, `shared/`, decisões transversais.
- **Responsabilidades**:
  - Definir e manter o modelo canônico da Timeline (`Project`, `Sequence`, `Track`, `Clip`, `MediaAsset`).
  - Especificar o protocolo de comunicação IPC entre o frontend Flutter e o sidecar Python.
  - Garantir consistência temporal (frames, `timebase`, `ntsc`) entre preview, cortes e exportação XML.
  - Orientar empacotamento multiplataforma (Windows e macOS).

### 2. `flutter-ui-engineer` — Engenheiro Flutter Desktop & Timeline UI
- **Escopo**: `frontend/`
- **Responsabilidades**:
  - Interface desktop responsiva para Windows e macOS.
  - Timeline multi-layer com `CustomPainter` de alta performance, zoom, scroll e playhead.
  - Renderização de audiowaves estilo Premiere.
  - Ferramentas de Navalha (split) e Trim frontal/traseiro, além de controles de volume.
  - Player de preview com proxies de baixa resolução (play, pause, acelerar, retroceder).

### 3. `audio-silence-engineer` — Engenheiro de Áudio & Detecção de Silêncio
- **Escopo**: `backend/src/audio_engine/`
- **Responsabilidades**:
  - Extração rápida de áudio PCM via FFmpeg + análise vetorizada em NumPy.
  - Algoritmo principal de detecção e corte automático de silêncios (threshold dBFS, duração mínima, padding pré/pós-fala, VAD opcional).
  - Geração de dados de picos de waveform em múltiplas resoluções para a UI.

### 4. `ffmpeg-media-engineer` — Engenheiro de FFmpeg & Mídia
- **Escopo**: `backend/src/media_processor/`
- **Responsabilidades**:
  - Inspeção de arquivos via `ffprobe` (FPS exato, timebase, resolução, duração, canais de áudio).
  - Geração de vídeos proxy em baixa resolução otimizados para scrubbing, aceleração e retrocesso.
  - Extração de thumbnails e gerenciamento de cache de mídia.

### 5. `premiere-xml-engineer` — Engenheiro de Exportação XML (Adobe Premiere)
- **Escopo**: `backend/src/xml_exporter/`
- **Responsabilidades**:
  - Conversão do projeto/timeline para **Final Cut Pro 7 XML (`xmeml` v4/v5)** compatível com Adobe Premiere Pro.
  - Mapeamento exato de múltiplas faixas de vídeo/áudio, imagens, cortes, trims, links A/V e volumes.
  - Formatação correta de `pathurl` para Windows e macOS.

### 6. `qa-verifier` — Engenheiro de QA & Testes
- **Escopo**: `backend/tests/`, `frontend/test/`
- **Responsabilidades**:
  - Testes unitários e de integração (Python `pytest` e Flutter `flutter test`).
  - Validação de contratos JSON entre frontend e backend.
  - Testes de regressão para matemática de frames, detecção de silêncio e validade de XML.

## Convenções Gerais

- **Sem exportação de vídeo final**: O aplicativo não renderiza vídeo final; todo o esforço de mídia é voltado para preview rápido (proxy) e exportação fiel em XML.
- **Contratos compartilhados**: Qualquer alteração no formato de projeto ou mensagens IPC deve atualizar `shared/schemas/` e ser refletida em ambos os lados (Dart e Python).
- **Multiplataforma**: Evitar caminhos hardcoded ou APIs exclusivas de um sistema operacional sem abstração para Windows e macOS.
