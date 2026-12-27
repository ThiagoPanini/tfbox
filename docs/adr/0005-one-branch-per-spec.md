# Uma branch de trabalho por spec

## Contexto

Quem implementa são agentes de IA, e escolher um nome de branch a cada trabalho gasta tempo sem retorno. Além disso, a credencial da AWS só pode chegar às branches do mantenedor, nunca à de um bot.

Até 2026-12-26, a resposta era uma branch única, de nome fixo, e uma implementação por vez. Com várias specs prontas, cada uma esperava a anterior entrar na `main`. O mantenedor quer várias ao mesmo tempo, cada uma numa sessão, e nenhuma esperando por ele.

## Decisão

Cada spec é implementada na própria branch, `feature/spec-<número>`, num worktree só dela. O nome sai do número da issue, então continua não havendo o que escolher.

O que existe um só para todas anda em fila, sem que uma sessão precise falar com a outra:

- **A conta de teste.** Uma execução por vez chega à AWS, porque a limpeza apaga o que qualquer uma criou. As outras esperam, e nenhuma é cancelada.
- **O papel de teste.** Ele muda só pela `feature/harness`, que é de uma sessão por vez e entra na `main` antes do módulo. `infra/test-role/apply.sh` recusa aplicá-lo a partir de outro commit, porque isso tiraria da conta a permissão que outra spec acabou de ganhar.
- **A `main`.** Um PR só entra se a branch dele tiver tudo o que já está nela.

Ficam de fora só as branches locais temporárias de worktree, que nunca vão para o remoto, e as do bot de dependências.

## Consequências

- Uma spec que muda o papel tem dois PRs: o do que é de todas e o do módulo.
- Quando uma spec entra, as outras atualizam a branch e esperam a CI de novo. O que já foi provado na AWS, em qualquer uma delas, não é aplicado outra vez.
- Duas specs que mudam o mesmo módulo não são implementadas ao mesmo tempo.
- O nome faz parte da fronteira com a AWS: o environment `aws-test` aceita `feature/*`. Quem escreve no repositório alcança o papel de teste, como antes. Mudar o padrão exige mudar também `infra/github/settings.json` e aplicar com `mise run github-settings --apply`.
- Uma fila para a AWS basta por enquanto. Somando duas a duas, com os tempos reais, as specs de módulo já entregues, a espera média ficou abaixo de 3 minutos por apply. Aplicar ao mesmo tempo pediria um papel e uma limpeza por spec.
