# Issue tracker: GitHub

Issues e specs deste repo vivem como GitHub issues. Use a CLI `gh` para todas as operações; dentro do clone, ela infere o repo.

## Convenções

- **Criar**: `gh issue create --title "..." --body "..."`. Heredoc para corpo com várias linhas.
- **Ler**: `gh issue view <n> --json number,title,body,labels,comments`.
- **Listar**: `gh issue list --state open --json number,title,body,labels,comments --jq '[.[] | {number, title, body, labels: [.labels[].name], comments: [.comments[].body]}]'`, com os filtros `--label` e `--state` que couberem.
- **Sub-issue**: `gh issue create --parent <pai> ...` ou `gh issue edit <pai> --add-sub-issue <filho>` (`gh` 2.94+). Em `gh` mais antigo: `gh api --method POST repos/<owner>/<repo>/issues/<pai>/sub_issues -F sub_issue_id=<id-do-banco>`. Sem sub-issues, ponha `Part of #<pai>` no topo do corpo do filho.
- **Comentar**: `gh issue comment <n> --body "..."`.
- **Labels**: `gh issue edit <n> --add-label "..."` / `--remove-label "..."`.
- **Fechar**: `gh issue close <n> --comment "..."`.

## Pull requests como superfície de triagem

**PRs as a request surface: no.** _(`/triage` lê esta flag. Com `yes`, PRs externos passam pelos mesmos labels e estados das issues, usando os equivalentes `gh pr`.)_

O GitHub usa uma só numeração para issues e PRs: resolva um `#42` com `gh pr view 42` e, se falhar, `gh issue view 42`.

## Quando uma skill diz "publish to the issue tracker"

Crie uma GitHub issue.

As specs são implementadas ao mesmo tempo, então cada uma diz o que a outra precisa saber:

- os módulos que muda, porque duas que mudam o mesmo módulo não andam juntas;
- o número do ADR novo, se houver um: o seguinte ao maior entre `docs/adr/` e as specs abertas;
- os tickets do que é de todas as specs, como o papel de teste e a limpeza, separados dos do módulo, porque vão antes, pela `feature/harness` ([entrega](../delivery.md)).

Nos tickets de uma spec, a dúvida que só a AWS responde vem primeiro: cada item de "A confirmar no primeiro apply" entra no primeiro ticket que a CI aplica, nem que seja só um argumento a mais num exemplo. A resposta chega antes do código que depende dela.

## Quando uma skill diz "fetch the relevant ticket"

Leia a issue como em **Ler**.

## Operações de wayfinding

Usadas por `/wayfinder`. O **mapa** é uma issue com issues **filhas** como tickets.

- **Mapa**: uma issue com o label `wayfinder:map`, com Notes / Decisions-so-far / Fog no corpo.
- **Ticket filho**: sub-issue do mapa. Sem sub-issues, entra numa task list no corpo do mapa e leva `Part of #<mapa>` no topo. Labels: `wayfinder:<type>` (`research`/`prototype`/`grilling`/`task`). Ao ser assumido, é atribuído a quem o conduz.
- **Bloqueio**: dependências nativas do GitHub. `gh api --method POST repos/<owner>/<repo>/issues/<filho>/dependencies/blocked_by -F issue_id=<id-do-banco-do-bloqueador>`, com o id obtido por `gh api repos/<owner>/<repo>/issues/<n> --jq .id`. Sem dependências, use `Blocked by: #<n>, #<n>` no topo do corpo. O ticket está livre quando todos os bloqueadores fecharam.
- **Fronteira**: liste os filhos abertos do mapa, descarte os que têm bloqueador aberto (`issue_dependencies_summary.blocked_by > 0` ou a linha `Blocked by`) ou responsável; vence o primeiro na ordem do mapa.
- **Assumir**: `gh issue edit <n> --add-assignee @me`, a primeira escrita da sessão.
- **Resolver**: `gh issue comment <n> --body "<resposta>"`, `gh issue close <n>` e um ponteiro (resumo + link) em Decisions-so-far no mapa.
