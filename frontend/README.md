# Frontend — Flutter Desktop (Windows & macOS)

Aplicação desktop em Flutter responsável pela interface de edição, timeline multi-layer, visualização de audiowaves e preview de vídeo em baixa resolução.

## Inicialização do Projeto Flutter

Quando o SDK do Flutter estiver instalado no ambiente, inicialize o esqueleto nativo Windows/macOS dentro desta pasta:

```bash
cd frontend
flutter create . --platforms=windows,macos --project-name editor_de_cortes
```

## Estrutura Planejada em `lib/`

```text
lib/
├── core/         # Constantes, tema escuro de edição, matemática de timecode/frames
├── models/       # Modelos Dart espelhando shared/schemas/project.schema.json
├── services/     # Cliente IPC para o sidecar Python e controle de mídia/proxy
├── state/        # Gerenciamento de estado da timeline (undo/redo, seleção, navalha/trim)
└── ui/
    ├── media_bin/  # Painel de importação (vídeos, áudios, imagens)
    ├── player/     # Preview com proxy (play, pause, acelerar, retroceder)
    └── timeline/   # Multi-layer tracks, audiowaves, playhead, navalha, trim, volume
```
