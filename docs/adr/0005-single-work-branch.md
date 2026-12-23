# Branch de trabalho única, de nome fixo

## Contexto

Quem implementa são agentes de IA, e escolher um nome de branch a cada trabalho gasta tempo sem retorno. Além disso, a credencial da AWS só pode chegar à branch do mantenedor, nunca à de um bot.

## Decisão

Toda implementação usa a branch `feature/improving-modules`, que integra o trabalho e é a origem do PR. Ela é recriada a partir da `main` no início de cada implementação e apagada no merge.

Ficam de fora só as branches locais temporárias de worktree, que nunca vão para o remoto, e as do bot de dependências.

## Consequências

- Há uma implementação por vez. O paralelismo acontece dentro dela, em worktrees integrados localmente ([`docs/delivery.md`](../delivery.md)).
- O nome faz parte da fronteira com a AWS: o environment `aws-test` só aceita essa branch. Renomeá-la exige mudar também `infra/github/settings.json` e aplicar com `mise run github-settings --apply`.
