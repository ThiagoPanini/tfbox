# Domain docs

Como as skills de engenharia consomem a documentação de domínio deste repo. Layout: **single-context**.

## Antes de explorar, leia

- `GLOSSARY.md`, na raiz.
- Os ADRs de `docs/adr/` que tocam a área em que você vai trabalhar.

Se algum não existir, siga em silêncio: não aponte a ausência nem sugira criar. A skill `/domain-modeling` (alcançada por `/grill-with-docs` e `/improve-codebase-architecture`) cria esses arquivos quando um termo ou uma decisão se resolve.

## Use o vocabulário do glossário

Ao nomear um conceito de domínio (título de issue, proposta de refactor, hipótese, nome de teste), use o termo como definido em `GLOSSARY.md`, sem cair nos sinônimos que ele manda evitar.

Conceito que falta no glossário é um sinal: ou você está inventando linguagem que o projeto não usa, ou há uma lacuna real (anote para `/domain-modeling`).

## Aponte conflitos com ADRs

Se a sua saída contradiz um ADR, diga explicitamente em vez de sobrepor em silêncio:

> _Contradiz o ADR-0007, mas vale reabrir porque…_
