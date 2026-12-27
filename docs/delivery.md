# Protocolo de entrega

Como uma spec vai da branch de trabalho dela até a `main`. Cada spec tem a sua, `feature/spec-<número>`, e várias podem ser implementadas ao mesmo tempo, cada uma numa sessão ([ADR-0005](adr/0005-one-branch-per-spec.md)). Nenhum passo exige que uma sessão fale com a outra.

Ficam fora deste protocolo os PRs do Renovate (`gh pr list --app renovate`), que atualizam ferramentas, providers e actions: minor e patch entram sozinhos com o gate verde, e major espera o merge do mantenedor. Eles abrem às segundas-feiras, com versões lançadas há pelo menos 7 dias. A correção de um alerta de segurança abre na hora.

## 1. Abrir a branch de trabalho

O checkout principal fica na `main`, porque as outras sessões também o leem: nunca troque a branch dele. Trabalhe num worktree só da spec:

```bash
git fetch --prune origin
git branch --all --list '*feature/*'
git worktree add --no-track -b feature/spec-<n> ~/.cache/tfbox-worktrees/spec-<n> origin/main
```

Entre nele com a ferramenta `EnterWorktree`, pelo `path`, rode `mise run setup` e publique com `git push -u origin feature/spec-<n>`.

- **A branch da spec já existe no remoto**: a implementação dela já começou. Continue nela.
- **Só existe a local**: é trabalho nunca publicado ou sobra de uma spec já entregue. Descubra qual dos dois antes de apagar.
- **Outra spec em andamento muda um módulo que a sua também muda**: a sua começa quando a outra entrar na `main`. Cada spec lista os módulos que muda.

Um trabalho sem spec, como uma retrospectiva, usa a `feature/harness`, do passo 2.

Antes do primeiro ticket, leia todos eles e peça ao mantenedor, numa só mensagem, os passos que só ele faz. A sessão da AWS (`aws login --profile tfbox`) entra aqui: ela dura no máximo 12 horas e pode vencer bem antes. Só espera a revisão o passo que aplica algo escrito nesta spec, como o papel de teste.

**Se ele pediu uma execução sem acompanhamento, nada espera por ele.** A sessão da AWS já vem aberta: confira que ela responde. Na dúvida, decida pela spec e pelo padrão de módulo, registre no ticket e siga. O que só ele pode decidir vai para um comentário na spec.

## 2. Entregar antes o que é de todas as specs

O papel de teste é um só na conta. O que a spec muda nele, no lint dele, na limpeza, na AWS CLI falsa e nos documentos deles entra na `main` antes do módulo, num PR próprio, pela `feature/harness`. Essa branch é de uma sessão por vez: enquanto existe no remoto, é de quem a criou.

```bash
# espera a vez; rode em segundo plano e adiante os tickets do módulo, que só dependem dela no apply real
while git ls-remote --exit-code origin refs/heads/feature/harness >/dev/null; do sleep 60; done

git fetch --prune origin
git worktree add --no-track -b harness-<n> ~/.cache/tfbox-worktrees/harness-<n> origin/main
# no worktree, já com um commit; os pushes seguintes são iguais
git push -u origin HEAD:refs/heads/feature/harness
```

- **Push recusado**: outra sessão chegou antes. Volte a esperar e, na sua vez, rode `git rebase origin/main` e o gate antes de tentar de novo.
- **O papel vem antes da limpeza**: [reaplique-o](aws-test-role.md#aplicar-e-reaplicar) antes do push que leva a limpeza nova, porque ela lista os tipos novos em toda execução.
- **O PR** sai com `gh pr create --head feature/harness` e segue o passo 4. No merge, leve a `main` para a branch da spec com `git merge origin/main`, e apague o worktree e a branch local.
- **Serviço novo no papel**: depois do merge, integre o ticket do núcleo do módulo, faça o push e espere o apply real dele antes de integrar os outros. A AWS pede permissões que a referência de autorização não lista, e só o apply as mostra, enquanto a sessão ainda está aberta.
- **Uma permissão que falte depois** volta por aqui, num PR pequeno. Com o papel reaplicado, rode de novo o apply que falhou, sem esperar o merge: `gh run rerun <id> --failed`. Já um conserto na limpeza pode ir na branch da spec.
- **Branch parada**, sem commit nem execução da CI há mais de 2 horas: a sessão dona caiu. Termine o PR dela e siga com o seu.

## 3. Trabalhar em worktrees

Cada ticket é feito num worktree, com uma branch local temporária, que nunca vai para o remoto e parte da ponta da branch de trabalho:

```bash
git worktree add -b <branch> <caminho> feature/spec-<n>
```

Um worktree criado por outra ferramenta pode nascer da `main`. Nesse caso, antes do primeiro commit, rode nele `git reset --hard feature/spec-<n>`.

Integre por rebase e fast-forward, sem commit de merge, porque o releaser publica cada merge como uma linha no changelog de cada módulo tocado:

```bash
# no worktree do ticket; depois do rebase, rode o gate de novo
git rebase feature/spec-<n>

# no worktree da spec
git merge --ff-only <branch>
git worktree remove <caminho>
git branch -d <branch>
```

Um ticket bloqueado só por um passo humano, pela CI ou pela vez na `feature/harness` pode ser construído antes, no worktree dele. Integre na ordem dos tickets.

Os gates da máquina esperam uns pelos outros, mesmo em worktrees e sessões diferentes, porque cada um ocupa boa parte da memória.

### Com subagentes

Um subagente que implementa recebe o número do ticket, o caminho do worktree e este passo, e da spec lê só as seções que o ticket cita. A sessão principal integra, faz o push e escreve nas issues. Ponha no prompt o que nenhum documento mostra:

- Rascunhos ficam em `~/.cache/tfbox-worktrees/`, porque o `/tmp` pode ser memória e sumir numa queda.
- O `terraform-ls` é do editor do mantenedor, e continua rodando mesmo que ocupe muita memória.
- O relato traz os commits, o gate que rodou, os critérios que só a CI prova e o que foi decidido além do ticket.

Comece cada ticket com um subagente novo, que lê o que precisa: uma cópia da sessão paga de novo por toda a conversa dela. Integre pelo relato e pelo gate verde. A leitura do código é da revisão.

### Revisão

Com o último ticket integrado, e antes do push que o leva, revise o diff inteiro da spec contra ela e contra o `docs/module-standard.md`, com revisores que não escreveram o código. Assim a CI aplica uma vez só o que já foi corrigido.

Faça cada correção com `git commit --fixup=<commit>`, no commit que trouxe o erro, e antes do push junte todas com `git rebase --autosquash <base>`, em que a base é o último commit já publicado, ou a `main`. O erro de um commit já publicado leva um commit próprio.

## 4. Abrir o PR

- Um por spec, da branch de trabalho para a `main`, em rascunho enquanto faltar ticket. O da `feature/harness` é outro, e entra antes.
- O título, em inglês, segue o formato dos commits, porque vira o título do commit de squash na `main` e abre o changelog de cada módulo alterado. Nenhum check o lê. O corpo é em português e não vai para o changelog.
- O corpo traz um `Closes #<n>` para cada ticket entregue. A spec fica de fora: ela só fecha no passo 5.
- Acompanhe a CI de cada push com `mise run ci:watch` em segundo plano, e siga quando ele terminar: consultar a execução no meio só gasta contexto. Ele também serve antes de o PR existir. No fim, resume os jobs e o que cada exemplo criou e esperou e, se algum falhar, mostra o log dele: corrija na branch de trabalho.
- Para fazer vários pushes seguidos, espere entre eles com `mise run ci:watch --checks`. Um push novo cancela os checks do anterior, mas nunca um apply: os de todas as specs entram numa fila, um por vez.
- Confira o comentário do plano de release: ele lista cada módulo alterado e a versão que vai sair. Mudança só em testes ou exemplos não gera versão. Módulo ou versão inesperada se corrige nos commits, antes do merge.
- Com todos os tickets entregues, rode `gh pr ready` e `gh pr merge --auto --squash`. O PR entra sozinho quando `gate` ficar verde. Ele só está entregue quando `gh pr view --json state` mostrar `MERGED`.
- **`gate` verde e PR parado**: outra spec entrou antes, e o GitHub espera a branch ter tudo o que está na `main`. Rode `gh pr update-branch` e `git pull --ff-only`, e acompanhe a execução nova, que não aplica de novo o que já foi provado. Se o comando recusar por conflito, rode `git merge origin/main`, resolva, passe o gate e faça o push. Esse merge não vai para o changelog, porque não toca o módulo da spec.

## 5. Encerrar a spec

Confira a publicação de cada módulo alterado: a tag e o release `aws/<módulo>/vX.Y.Z` (`gh release list`) na versão que o plano anunciava, e a página da Wiki com o snippet nessa versão. Se a publicação parou no meio, rode de novo o job `publish` do PR.

No merge, o GitHub apaga a branch remota. Saia do worktree, apague-o com a branch local e feche a issue da spec:

```bash
# no checkout principal
git pull --prune --ff-only
git worktree remove ~/.cache/tfbox-worktrees/spec-<n>
git branch -D feature/spec-<n>
```
