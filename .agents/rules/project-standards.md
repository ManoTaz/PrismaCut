---
trigger: always_on
---

# Regras do Projeto — Editor de Cortes

1. **Escopo do Produto**: Este software é focado em montagem rápida, corte de silêncios e exportação XML para Adobe Premiere Pro. Não implementar renderização/exportação de vídeo final.
2. **Fonte Única de Verdade**: O modelo de dados da timeline e os contratos IPC devem seguir os schemas em `shared/schemas/`.
3. **Precisão Temporal**: Sempre trabalhar com unidades determinísticas (frames baseados no `timebase` da sequência ou microssegundos inteiros) para evitar dessincronia entre áudio, vídeo, cortes e XML.
4. **Cross-Platform**: Todo código de UI (Flutter) e backend (Python/FFmpeg) deve funcionar tanto em **Windows** quanto em **macOS** (atenção especial a separadores de caminho e `pathurl` no XML).
5. **Qualidade e Testes**: Alterações em matemática de timeline, detecção de silêncio ou geração de XML devem ser acompanhadas de testes automatizados.
