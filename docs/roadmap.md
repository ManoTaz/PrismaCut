# Roadmap de Desenvolvimento — Editor de Cortes

Este documento organiza as entregas do **Editor de Cortes** em fases incrementais, priorizando os dois pilares do produto (**corte automático de silêncios** e **exportação XML fiel para Adobe Premiere Pro**) antes do polimento visual e empacotamento.

---

## Fase 0 — Ambiente & Fundações *(Concluída)*
- [x] Definição da equipe de agentes (`AGENTS.md` e `.agents/rules/`).
- [x] Estrutura do monorepo (`frontend/`, `backend/`, `shared/`, `docs/`).
- [x] Schema canônico inicial (`shared/schemas/project.schema.json`).
- [x] Inicialização do projeto Flutter Desktop para Windows e macOS (`frontend/`).
- [x] Configurar ambiente Python (`.venv` com `numpy`, `pydantic`, `onnxruntime`, `pytest`).
- [x] Garantir `ffmpeg` e `ffprobe` disponíveis no ambiente de desenvolvimento.

---

## Fase 1 — Modelos Canônicos, IPC & Processamento de Mídia *(Concluída)*
**Agentes**: `architect`, `ffmpeg-media-engineer`, `qa-verifier`
- [x] Implementar modelos de dados (`Project`, `Sequence`, `Track`, `Clip`, `MediaAsset`) e matemática determinística de frames em Python e Dart.
- [x] Implementar módulo `media_processor` com `ffprobe` (FPS exato num/den, `timebase`, `ntsc`, duração em frames, resolução, canais de áudio).
- [x] Implementar geração de **proxies de baixa qualidade** (ex.: 360p/480p com GOP curto) e extração de thumbnails.
- [x] Implementar servidor/loop IPC JSON-RPC (`stdin`/`stdout`) em `backend/src/main.py` e cliente IPC no Flutter.
- [x] Testes unitários para matemática de frames e probing de mídia.

---

## Fase 2 — Motor de Áudio, Audiowaves & Corte Automático de Silêncio *(Concluída)*
**Agentes**: `audio-silence-engineer`, `qa-verifier`
- [x] Extração rápida de áudio PCM `f32le` via FFmpeg *pipe* direto para NumPy.
- [x] Gerador de picos de waveform `(min, max)` multi-resolução para renderização fluida na UI.
- [x] Algoritmo híbrido de **detecção de silêncio**:
  - Limiar por volume (`threshold_db`).
  - **VAD (Voice Activity Detection)** com `onnxruntime` (Silero VAD) para ignorar ruído de fundo.
  - Duração mínima de silêncio e margens (*padding* pré e pós-fala).
- [x] Conversão dos intervalos de fala em clipes/cortes na timeline (modo *Ripple Delete* e modo *Split*).
- [x] Testes automatizados com cenários de áudio sintéticos e reais.

---

## Fase 3 — Exportador XML para Adobe Premiere Pro *(Core — Backend Concluído)*
**Agentes**: `premiere-xml-engineer`, `qa-verifier`
- [x] Gerador de **Final Cut Pro 7 XML (`xmeml` v4/v5)** em `backend/src/xml_exporter/`.
- [x] Mapeamento fiel de múltiplas layers de vídeo e áudio, imagens importadas, cortes, trims (`start`/`end`/`in`/`out`), links A/V e volumes (`audiolevels`).
- [x] Formatação de `pathurl` compatível com Windows e macOS e cálculo correto de `timebase`/`ntsc`.
- [x] Suíte de testes de validação estrutural XML (`pytest`) + pronto para teste de importação real no Adobe Premiere Pro.

---

## Fase 4 — Interface Desktop, Timeline Multi-Layer & Ferramentas de Edição *(Concluída)*
**Agentes**: `flutter-ui-engineer`, `architect`
- [x] Layout principal escuro de edição (Media Bin, Preview Player, Timeline, Painel de Silêncio/Exportação).
- [x] Importação de vídeos, áudios e imagens (`file_picker`).
- [x] Timeline multi-layer com `CustomPainter`, régua de tempo, playhead, zoom horizontal e scroll.
- [x] Renderização de **audiowaves** estilo Premiere nos clipes de áudio (`WaveformPainter`).
- [x] Ferramentas de edição:
  - **Seleção** e múltiplas camadas de vídeo/áudio.
  - **Navalha (Razor)** para corte exato com preservação de vínculo A/V.
  - **Trim frente e trás** arrastando as bordas dos clipes.
  - **Ajuste de volume** e mute por faixa.
  - Sistema de **Undo / Redo**.
- [x] Interface do **Corte Automático de Silêncios** (controles de threshold, VAD, duração mínima e padding).

---

## Fase 5 — Preview Player Multi-Layer & Controles de Reprodução *(Concluída)*
**Agentes**: `flutter-ui-engineer`, `ffmpeg-media-engineer`
- [x] Integração com `media_kit` (`libmpv`) reproduzindo os proxies de baixa resolução.
- [x] **Composição multi-layer** sincronizada (`Stack` de camadas de vídeo ativas e overlays de imagem).
- [x] Controles de **Play, Pause, Acelerar (2x/4x/8x) e Retroceder/Scrubbing** sincronizados com o playhead e áudio da timeline.

---

## Fase 6 — QA Ponta a Ponta & Empacotamento
**Agentes**: `qa-verifier`, `architect`
- [ ] Testes de integração ponta a ponta (importar mídia → detectar silêncios com VAD → editar com navalha/trim/volume → exportar XML).
- [ ] Testes de regressão em caminhos com acentos/espaços no Windows e macOS.
- [ ] Empacotamento do sidecar Python (`PyInstaller`/`Nuitka`) + binários FFmpeg junto ao app Flutter para distribuição.
