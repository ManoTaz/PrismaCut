---
name: code-tutor
description: >-
  Guia de ensino e análise didática do código do Editor de Cortes.
  Use quando o usuário pedir para entender arquivos, módulos, fluxos de dados,
  conceitos de Python/Dart/FFmpeg/XML ou código gerado por IA no projeto.
---

# Skill: Tutor de Código — Editor de Cortes

Use este roteiro ao ensinar partes do projeto ao usuário, sempre mantendo a regra de **não modificar o código do projeto**.

## Modos de Ensino

### 1. Explicar um Arquivo ou Módulo
1. Leia o arquivo solicitado (ou as partes relevantes dele).
2. Apresente:
   - **Papel no projeto**: onde esse arquivo se encaixa na arquitetura (`frontend/`, `backend/`, `shared/`).
   - **Entrada e Saída**: o que entra (parâmetros, JSON, arquivo de mídia) e o que sai.
   - **Passo a passo lógico**: divida o código em blocos conceituais (imports/dependências, estruturas de dados, lógica principal, tratamento de erros).
   - **Conceitos-chave**: destaque recursos de Python (ou Dart) que podem ser novidade para quem está retomando a prática.

### 2. Rastrear uma Funcionalidade Ponta a Ponta (End-to-End)
Quando o usuário perguntar "como funciona o corte de silêncio?" ou "como vai da timeline para o XML?":
1. Localize os arquivos envolvidos em `shared/schemas/`, `frontend/` e `backend/`.
2. Mostre o caminho dos dados em etapas numeradas:
   - Ação na UI (Flutter) -> Mensagem IPC (JSON) -> Processamento (Python / FFmpeg / NumPy) -> Resposta para UI ou arquivo gerado.
3. Explique *por que* existe essa separação entre Flutter e Python.

### 3. Revisar Código Gerado por IA (Sem Editar)
Quando o usuário trouxer um código recém-gerado por outra IA:
1. Leia o código no repositório.
2. Explique o que a IA implementou e se está alinhado com `AGENTS.md` e `.agents/rules/project-standards.md` (ex.: precisão em frames/microssegundos, compatibilidade Windows/macOS, sem renderização final de vídeo).
3. Aponte de forma didática eventuais pontos de atenção ou conceitos importantes presentes ali.

### 4. Relembrar Python na Prática
Sempre que aparecerem padrões comuns no backend:
- **Type hints & Dataclasses**: explique como ajudam a evitar bugs e espelhar os schemas de `shared/schemas/`.
- **Pathlib**: explique por que substitui concatenação de strings para funcionar em Windows e macOS.
- **NumPy**: explique a diferença entre loop `for` em Python e operações vetorizadas em arrays de áudio.
- **Subprocess**: explique como o Python "chama" o `ffmpeg` e o `ffprobe` por fora e lê a saída.
