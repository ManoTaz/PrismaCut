# Editor de Cortes

Software desktop simples e rápido focado em **montagem de vídeo, corte automático de silêncios e exportação XML para Adobe Premiere Pro** (sem renderização/exportação de vídeo final).

## Funcionalidades Principais

- **Importação de Mídia**: Vídeos, áudios e imagens.
- **Timeline Multi-Layer**: Múltiplas faixas de vídeo e áudio.
- **Audiowaves**: Visualização de forma de onda nas faixas de áudio estilo Adobe Premiere.
- **Edição Precisa**:
  - Ferramenta de **Navalha (Razor)** para cortes em qualquer ponto.
  - Ferramenta de **Trim frente e trás** nas bordas dos clipes.
  - Ajuste de **volume** por faixa/clipe.
- **Preview de Alta Performance**:
  - Preview em **baixa qualidade (proxy)** para scrubbing fluido.
  - Controles de **Play, Pause, Acelerar e Retroceder**.
- **Corte Automático de Silêncios** *(Core)*: Análise de áudio para detectar e remover/cortar silêncios automaticamente com parâmetros configuráveis.
- **Exportação XML para Adobe Premiere** *(Core)*: Geração de arquivo Final Cut Pro 7 XML (`xmeml`) compatível com Adobe Premiere Pro, preservando camadas, cortes, trims, imagens e níveis de áudio.

## Stack Tecnológica

- **Frontend Desktop (Windows & macOS)**: Flutter
- **Motor de Análise de Áudio & Backend**: Python (sidecar local)
- **Processamento Audiovisual**: FFmpeg / FFprobe
- **Integração Profissional**: FCP7 XML (`xmeml`)

## Estrutura do Repositório

```text
.
├── .agents/          # Regras e configurações persistentes de agentes
├── backend/          # Motor Python (análise de áudio, FFmpeg, exportador XML)
├── docs/             # Especificações técnicas e arquitetura
├── frontend/         # Aplicação desktop Flutter (Windows / macOS)
├── shared/           # Contratos e schemas JSON compartilhados (Flutter <-> Python)
├── AGENTS.md         # Definição da equipe de agentes e papéis
└── README.md
```
