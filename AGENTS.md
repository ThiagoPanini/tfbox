# tfbox

Biblioteca de módulos Terraform para AWS. Cada diretório sob `modules/aws/` é um **módulo**, com versão própria. O resto é o **arnês**, que existe para verificar, entregar e publicar os módulos.

## Preparação

Num clone ou worktree novo, antes de tudo:

```bash
mise run setup
```

O pré-requisito é o [mise](https://mise.jdx.dev), em Linux x64: ele instala as ferramentas nas versões fixadas, os providers e os hooks de git. Fora das tarefas, chame as ferramentas por ele: `mise exec -- terraform fmt -recursive modules/aws/<módulo>`.

## Gate

O trabalho está pronto quando o gate fica verde para o que você mudou.

```bash
# um módulo: no Terraform atual e no mínimo
mise run check modules/aws/<módulo>
MISE_ENV=tfmin mise run check modules/aws/<módulo>

# o arnês: o repositório inteiro e a prova de que cada check acusa
mise run check
mise run test:gate
mise run test:ci
mise run test:github-settings
```

## Regras

- **Nunca enfraqueça um gate.** O vermelho se resolve no código que ele acusa. Pular um check ou um hook (`--no-verify`), baixar severidade, esvaziar um teste e abrir exceção sem motivo real são enfraquecer. Se o errado é o check, conserte-o num commit só dele, com o caso em `mise-tasks/test/`, e diga isso no PR.
- **Só a CI aplica módulo na AWS.** Na máquina, use o gate, que dispensa credencial, e nunca rode `terraform apply`. A conta só é operada da máquina para reaplicar o papel de teste ou a pedido do mantenedor, com a sessão temporária que ele abre no perfil `tfbox`: avise antes do primeiro comando e não a repasse a subagentes. `terraform test` só com `-filter=tests/unit.tftest.hcl`: sem o filtro ele executa também o teste de integração, que faz apply.
- **Branch única.** Toda implementação acontece em `feature/improving-modules`, e nenhuma outra branch vai para o remoto.
- **Commits.** Conventional Commits, com tipo e escopo em inglês: `feat(sqs-queue)!: reconstrói a fila`. Commit que toca um módulo toca só ele e o leva como escopo. A CI confere todos os commits da branch; na máquina, `mise run check:commits`. A versão de cada módulo sai dos commits que o tocam: `!` é major, `feat` é minor, o resto é patch. O corpo vai inteiro para o release: escreva para quem consome o módulo.
- **Configuração do GitHub.** Fica em `infra/github/settings.json` e só muda por ele. `mise run github-settings` mostra o que difere no repositório, e `--apply` escreve.
- **Idioma.** Em inglês: nomes de arquivo e tudo dentro de código, scripts e `.tf`, inclusive comentários, descrições e mensagens de erro. Em português: documentação, issues, PRs e o texto dos commits.

## Leia antes de

- Criar, mudar ou revisar um módulo: `docs/module-standard.md`.
- Escrever exemplo ou teste de integração, ou corrigir um `AccessDenied` na CI: `docs/aws-test-role.md`.
- Abrir a branch de trabalho, criar ou integrar worktree, abrir o PR ou encerrar a spec: `docs/delivery.md`.

## Agent skills

### Issue tracker

Issues e specs vivem nas GitHub Issues de `ThiagoPanini/tfbox`, via `gh`. Ver `docs/agents/issue-tracker.md`.

### Triage labels

Os cinco papéis canônicos, sem aliases. Ver `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` e `docs/adr/` na raiz. Ver `docs/agents/domain.md`.
