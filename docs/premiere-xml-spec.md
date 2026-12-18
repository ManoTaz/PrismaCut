# Especificação de Exportação XML — Adobe Premiere Pro

## Formato Alvo

O Adobe Premiere Pro importa e exporta nativamente o formato **Final Cut Pro 7 XML (`xmeml` versão 4 ou 5)**.

## Estrutura Básica Esperada

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE xmeml>
<xmeml version="4">
  <sequence>
    <name>Sequencia 01</name>
    <duration>1800</duration>
    <rate>
      <timebase>30</timebase>
      <ntsc>FALSE</ntsc>
    </rate>
    <media>
      <video>
        <format>...</format>
        <track>
          <clipitem id="clipitem-1">...</clipitem>
        </track>
      </video>
      <audio>
        <track>
          <clipitem id="clipitem-2">...</clipitem>
        </track>
      </audio>
    </media>
  </sequence>
</xmeml>
```

## Pontos Críticos de Compatibilidade

1. **Matemática de Frames (`start`, `end`, `in`, `out`)**:
   - `start` e `end`: posição do clipe na **timeline** (em frames).
   - `in` e `out`: trecho utilizado dentro do **arquivo de mídia original** (em frames).
   - Regra invariante: `(end - start) == (out - in)` para clipes sem alteração de velocidade.
2. **Timebase e NTSC**:
   - 23.976 fps -> `timebase = 24`, `ntsc = TRUE`
   - 29.97 fps -> `timebase = 30`, `ntsc = TRUE`
   - 24, 25, 30, 60 fps exatos -> `ntsc = FALSE`
3. **Múltiplas Layers**:
   - Cada camada de vídeo vira um `<track>` dentro de `<video>`.
   - Cada camada de áudio vira um `<track>` dentro de `<audio>`.
   - Imagens importadas são representadas como `<clipitem>` em `<video><track>` com duração definida pelos trims na timeline.
4. **Clipes Vinculados (Vídeo + Áudio)**:
   - Usar elementos `<link>` referenciando os `id`s dos `<clipitem>` de vídeo e áudio correspondentes para que no Premiere eles continuem agrupados/vinculados.
5. **Volume das Faixas/Clipes**:
   - Mapear o ganho de áudio através do filtro `<effect>` (`Audio Levels` / `volume`) com nível linear convertido a partir de dB (`10 ** (db / 20)`).
6. **`pathurl` Multiplataforma**:
   - Windows: `file://localhost/D%3A/Caminho/arquivo.mp4`
   - macOS: `file://localhost/Users/nome/Caminho/arquivo.mp4`
