# Wiki como documentação de referência

## Contexto

Quem consome um módulo precisa de uma referência navegável: o que ele cria, como usá-lo na versão atual, entradas, saídas e changelog. O repositório já teve um catálogo web próprio, que custava mais manutenção que os módulos: concentrava os PRs de dependência e impunha ao HCL convenções que não serviam ao produto.

## Decisão

A documentação de referência de cada módulo é a página dele na Wiki do GitHub, gerada do código. Não há site nem README por módulo.

## Consequências

- Documentar um módulo é escrever o comentário de abertura do `main.tf` e as descrições de variáveis e outputs. A Wiki não se edita à mão: cada merge a regera inteira.
- As páginas são em inglês, como o código de onde saem, e o resto da documentação é em português.
- A página só muda quando o módulo é publicado. Antes disso, o texto se revisa no diff do módulo.
