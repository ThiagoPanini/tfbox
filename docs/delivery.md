# Protocolo de entrega

Como uma spec vai da branch de trabalho, `feature/improving-modules`, até a `main`. Cada spec é entregue por um único PR, e há uma implementação por vez ([ADR-0005](adr/0005-single-work-branch.md)).

Ficam fora deste protocolo os PRs do Renovate (`gh pr list --app renovate`), que atualizam ferramentas, providers e actions: minor e patch entram sozinhos com o gate verde, e major espera o merge do mantenedor. Eles abrem às segundas-feiras, com versões lançadas há pelo menos 7 dias. A correção de um alerta de segurança abre na hora.

## 1. Abrir a branch de trabalho

```bash
git fetch --prune origin
git branch --all --list '*feature/improving-modules'
```

- **Existe no remoto**: há uma implementação em andamento. Continue nela.
- **Não existe**: recrie a partir da `main` e publique.

  ```bash
  git switch --no-track -c feature/improving-modules origin/main
  git push -u origin feature/improving-modules
  ```

- **Só existe a local**: é trabalho nunca publicado ou sobra de uma spec já entregue. Descubra qual dos dois antes de apagar.

Antes do primeiro worktree, leia todos os tickets e peça ao mantenedor, numa só mensagem, os passos que só ele faz. A sessão da AWS (`aws login --profile tfbox`), que vale por até 12 horas, entra aqui. Só espera a revisão o passo que aplica algo escrito nesta spec, como o papel de teste.

## 2. Trabalhar em worktrees

Cada worktree usa uma branch local temporária, que nunca vai para o remoto e parte da ponta da branch de trabalho:

```bash
git worktree add -b <branch> <caminho> feature/improving-modules
```

Um worktree criado por outra ferramenta pode nascer da `main`. Nesse caso, antes do primeiro commit, rode nele `git reset --hard feature/improving-modules`.

Integre por rebase e fast-forward, sem commit de merge, porque o releaser publica cada merge como uma linha no changelog de cada módulo tocado:

```bash
# no worktree; depois do rebase, rode o gate de novo
git rebase feature/improving-modules

# no checkout da branch de trabalho
git merge --ff-only <branch>
git worktree remove <caminho>
git branch -d <branch>
```

Um ticket bloqueado só por um passo humano ou pela CI pode ser construído antes, no worktree dele. Integre na ordem dos tickets.

Os gates da máquina esperam uns pelos outros, mesmo em worktrees diferentes, porque cada um ocupa boa parte da memória.

### Com subagentes

Um subagente que implementa recebe o número do ticket, o caminho do worktree e este passo. A sessão principal integra, faz o push e escreve nas issues. Ponha no prompt o que nenhum documento mostra:

- Rascunhos ficam em `~/.cache/tfbox-worktrees/`, porque o `/tmp` pode ser memória e sumir numa queda.
- O `terraform-ls` é do editor do mantenedor, e continua rodando mesmo que ocupe muita memória.
- O relato traz os commits, o gate que rodou, os critérios que só a CI prova e o que foi decidido além do ticket.

## 3. Abrir o PR

- Um por spec, da branch de trabalho para a `main`, em rascunho enquanto faltar ticket.
- O título, em inglês, segue o formato dos commits, porque vira o título do commit de squash na `main` e abre o changelog de cada módulo alterado. Nenhum check o lê. O corpo é em português e não vai para o changelog.
- O corpo traz um `Closes #<n>` para cada ticket entregue. A spec fica de fora: ela só fecha no passo 4.
- Acompanhe a CI de cada push com `mise run ci:watch`, que também serve antes de o PR existir. Ele espera a execução terminar, resume os jobs e o que cada exemplo criou e, se algum falhar, mostra o log dele: corrija na branch de trabalho.
- Para fazer vários pushes seguidos, espere entre eles com `mise run ci:watch --checks`. Um push novo cancela os checks do anterior e toma o lugar do apply que ainda espera a vez, mas nunca para um apply que já começou.
- Confira o comentário do plano de release: ele lista cada módulo alterado e a versão que vai sair. Mudança só em testes ou exemplos não gera versão. Módulo ou versão inesperada se corrige nos commits, antes do merge.
- Com todos os tickets entregues, rode `gh pr ready` e `gh pr merge --auto --squash`. O PR entra sozinho quando `gate` ficar verde.

## 4. Encerrar a spec

Confira a publicação de cada módulo alterado: a tag e o release `aws/<módulo>/vX.Y.Z` (`gh release list`) na versão que o plano anunciava, e a página da Wiki com o snippet nessa versão. Se a publicação parou no meio, rode de novo o job `publish` do PR.

No merge, o GitHub apaga a branch remota. Apague a local, para que a próxima spec a recrie, e feche a issue da spec:

```bash
git switch main
git pull --prune --ff-only
git branch -D feature/improving-modules
```
