# Arquitetura do Sistema — Editor de Cortes

## Visão Geral

O aplicativo segue uma arquitetura **Desktop + Sidecar Local**:

- **Frontend (`frontend/`)**: Aplicação **Flutter Desktop** (Windows e macOS) responsável pela UI, timeline multi-layer, renderização de audiowaves, ferramentas de edição (navalha, trim, volume) e player de preview.
- **Backend (`backend/`)**: Processo **Python** executado como *sidecar* local, comunicando-se via **JSON-RPC (stdin/stdout ou WebSocket/HTTP local)** com o Flutter, orquestrando **FFmpeg/FFprobe**, análise de áudio em **NumPy** e geração de **FCP7 XML**.

```text
┌──────────────────────────────────────────────────────────┐
│                  Flutter Desktop (UI)                    │
│  Media Bin │ Preview Player (Proxy) │ Multi-Track Timeline│
└─────────────────────────┬────────────────────────────────┘
                          │ JSON-RPC (IPC)
┌─────────────────────────▼────────────────────────────────┐
│                Python Sidecar (Backend)                  │
│  audio_engine (NumPy) │ media_processor │ xml_exporter   │
└─────────────────────────┬────────────────────────────────┘
                          │ Subprocess / Pipe
┌─────────────────────────▼────────────────────────────────┐
│                    FFmpeg / FFprobe                      │
│   Metadata (ffprobe) │ PCM Audio │ Low-Res Proxy Video   │
└──────────────────────────────────────────────────────────┘
```

## Decisões e Recomendações Técnicas

### 1. Preview de Vídeo Multi-Layer (Play, Pause, Acelerar, Retroceder)
- **Desafio no Flutter Desktop**: O pacote padrão `video_player` tem limitações sérias para *scrubbing* frame a frame, velocidade variável (2x/4x) e reprodução reversa no Windows/macOS, além da necessidade de **compor todas as camadas** (múltiplos vídeos + imagens sobrepostas).
- **Solução Recomendada**:
  1. Usar **`media_kit`** (baseado em `libmpv`) para decodificação rápida multiplataforma.
  2. Gerar **proxies de baixa qualidade** via FFmpeg (ex: 360p/480p, GOP curto / all-I-frame ou ultrafast) no momento da importação, garantindo scrubbing instantâneo, baixo uso de CPU e resposta imediata ao acelerar/retroceder.
  3. **Composição Multi-Layer**: O player do Flutter deve renderizar uma pilha (`Stack`) sincronizada com o `playhead` da timeline, compondo as camadas de vídeo ativas e overlays de imagem da camada inferior para a superior.

### 2. Performance na Análise de Áudio (Python + FFmpeg)
- Evitar decodificar áudio em Python puro.
- Usar **FFmpeg** para decodificar o áudio diretamente para PCM bruto (`f32le`) via *pipe* para o **NumPy**, permitindo calcular picos de waveform e detectar silêncios em vídeos longos em poucos segundos.

### 3. Precisão Temporal (Sem Drift)
- Toda posição e duração na timeline deve ser armazenada em **frames inteiros** relativos ao `timebase` da sequência (ou microssegundos convertidos de forma determinística).
- Isso garante alinhamento exato entre o corte visual na timeline, o corte automático de silêncio e o XML importado no Adobe Premiere.

### 4. Distribuição
- Para o usuário final não precisar instalar Python ou FFmpeg manualmente, o backend Python deverá ser empacotado com **PyInstaller** ou **Nuitka** junto aos binários do FFmpeg na etapa de build/release.
