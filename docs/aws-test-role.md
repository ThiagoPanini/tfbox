# Papel de teste na AWS

A CI do tfbox prova os módulos com apply real usando o papel `tfbox-ci-test-role`, assumido por OIDC. Ele está definido em [`infra/test-role/template.yaml`](../infra/test-role/template.yaml) e é aplicado com [`infra/test-role/apply.sh`](../infra/test-role/apply.sh), pelo agente ou pelo mantenedor.

## Aplicar e reaplicar

Aplique uma vez e reaplique quando um PR mudar `infra/test-role/`, o que acontece quando um módulo exige um serviço ou uma permissão nova.

**O agente reaplica** com o commit já no remoto e a sessão que o mantenedor abre com `aws login --profile tfbox`:

```bash
set -o pipefail; AWS_PROFILE=tfbox REF=$(git rev-parse HEAD) infra/test-role/apply.sh 2>&1 | sed -E 's/[0-9]{12}/<conta>/g'
```

Ele avisa antes, mostrando o diff de `infra/test-role/`. O `sed` deixa o ID da conta fora da conversa.

**O mantenedor aplica** pelo CloudShell. O roteiro vem de uma branch em que agentes escrevem e roda com credenciais de administrador, então leia antes e aplique exatamente o commit que leu:

1. Leia `infra/test-role/` no commit que vai aplicar. Numa reaplicação, leia o diff em [`main...feature/improving-modules`](https://github.com/ThiagoPanini/tfbox/compare/main...feature/improving-modules).
2. No CloudShell da conta, com um usuário que administre IAM e CloudFormation, rode trocando `<sha>` por esse commit:

```bash
sha=<sha>; curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/$sha/infra/test-role/apply.sh | REF=$sha bash
```

O roteiro cria ou atualiza a stack `tfbox-ci-test-role`, registrada em `sa-east-1`, reaproveita o provedor OIDC do GitHub se a conta já tiver um e termina mostrando o ARN do papel e o comando `gh secret set` que o grava como `AWS_TEST_ROLE_ARN` no environment `aws-test`. Rode esse comando num terminal fora da sessão do agente, para o ARN não entrar na conversa.

A região da stack não é a dos testes. A stack só tem recursos do IAM, que é global, e mudá-la de região criaria uma segunda stack com os mesmos nomes. A região em que o papel age está no template.

Rodar de novo sem mudança não altera nada.

## Regras para exemplos e testes

O que foge disto recebe `AccessDenied`:

- A região é `ca-central-1`, que a CI entrega em `AWS_REGION`.
- Todo nome começa com `tfbox-test-`, inclusive o que o módulo deriva: `<nome>-trigger`, e não `trigger-<nome>`.
- Roles e políticas não usam `path`.
- Toda role leva o permissions boundary `tfbox-ci-test-boundary`, cujo ARN a CI entrega em `TF_VAR_permissions_boundary_arn`.
- Só o EventBridge e o SNS recebem permissão para invocar uma função, e o EventBridge só tem como alvo recursos de teste.

## Pedir uma permissão nova

Se a CI falhar com `AccessDenied`, a correção é no template, nunca no teste.

Antes de escrever a permissão, confira as fontes:

- **Referência de autorização**, em `https://servicereference.us-east-1.amazonaws.com/v1/<serviço>/<serviço>.json`: uma ação sem `Resources` só aceita `Resource: "*"`, e `ActionConditionKeys` lista as condições que ela aceita.
- **Código do provider AWS**: mostra o que um recurso chama de fato, inclusive em outro serviço (a tabela DynamoDB consulta o KMS). As chamadas se dividem entre o arquivo do recurso, o `tags_gen.go` e, nos serviços que o têm, o `find.go`:

  ```bash
  gh api 'repos/hashicorp/terraform-provider-aws/contents/internal/service/<serviço>/<recurso>.go?ref=v<versão>' -H 'Accept: application/vnd.github.raw'
  ```

- **Documentação da AWS**: troque `.html` por `.md` na URL da página. As páginas de cada guia estão no `llms.txt` dele, como em `https://docs.aws.amazon.com/AmazonECS/latest/developerguide/llms.txt`.

Para um serviço novo:

- acrescente `<serviço>:*` e o ARN com o prefixo `tfbox-test-` à declaração `TestResources`;
- acrescente à declaração `List` a ação de listagem de que a limpeza precisa;
- acrescente à declaração `DenyDataAccessInvocationAndNewKeys` as ações que leem dados ou executam código;
- ensine a limpeza, em `mise-tasks/ci/sweep`, a listar e apagar os recursos dele, com o caso em `mise-tasks/test/ci`.

`mise run check:test-role` mostra o tamanho da política. Ele recusa a que passa do limite do IAM, de 6144 caracteres sem contar espaços, e a que permite algo fora do prefixo. As exceções estão em `.cfn-lint/test_role_policy.py`, e acrescentar uma é mudar a fronteira de segurança.

## O que o papel pode e não pode

- Age sobre recursos `tfbox-test-*`, só em `ca-central-1` (o IAM é global), nos serviços SQS, SNS, DynamoDB, Lambda, CloudWatch Logs, EventBridge, ECS e IAM.
- Não chama as APIs que leem mensagens, itens de tabela ou eventos de log, nem as que invocam função. Não cria chave KMS.
- No ECS, só age sobre clusters de teste, e não executa contêiner: não cria serviço, não registra task definition, não roda task nem abre sessão num contêiner.
- Toda role que ele cria leva o boundary, que ele não consegue remover. A exceção é a service-linked role do ECS, a única desse tipo que ele pode criar: as permissões dela são fixadas pela AWS, e só o ECS a assume. Só passa roles de teste, e só ao Lambda.
- Não altera a si mesmo, a própria política nem o boundary.
- Só é assumido por este repositório, pelo environment `aws-test`, que só aceita a branch `feature/improving-modules`.

## Limpar sobras

Toda execução que aplica algum módulo termina com a limpeza, mesmo se falhar ou for cancelada. Ela apaga o que a execução criou e as sobras de qualquer outra, e reprova se algo restar. Enquanto ela não passa, a execução não vale como prova, e a seguinte aplica os mesmos módulos e limpa de novo.

Para uma fila, basta que a AWS aceite a exclusão, que não tem volta: o SQS pode listar a fila apagada por mais um minuto, e a limpeza não espera por isso.

Um cluster ECS com status inativo conta como apagado: a AWS pode continuar a devolvê-lo, e não documenta por quanto tempo. Em qualquer outro status, ele ainda é sobra.

Uma execução que não aplica nada não toca a AWS, nem para limpar. Para limpar à mão, com a branch de trabalho no remoto, que é a única que recebe credenciais:

```bash
gh workflow run apply.yml --ref feature/improving-modules
```

## Limites conhecidos

O IAM não fecha estes pontos. Quem controla o código que roda na branch de trabalho controla o que o papel faz.

- `ca-central-1` é reservada aos testes: **não crie nada nela**. Listagens não aceitam restrição por prefixo, e a limpeza depende delas, então o papel enxerga o que existir na região, inclusive as variáveis de ambiente das funções Lambda (`lambda:ListFunctions`) e o nome de todo cluster ECS (`ecs:ListClusters`).
- O IAM é global: o papel lista todas as roles da conta, com a política de confiança de cada uma, e todas as políticas.
- Uma regra de teste do EventBridge pode casar com **qualquer evento do barramento padrão da região de teste** e entregá-lo a uma função de teste, que tem saída para a internet. O IAM não distingue regra agendada de regra por padrão de evento. Ao trocar de região, evite `us-east-1`, `us-east-2`, `us-west-2`, `eu-north-1` e `ap-southeast-2`, que recebem eventos globais, de login no console ou cópias do AWS Health.
- Nos próprios recursos de teste, as negações de leitura e invocação têm volta: uma política de fila libera a leitura a outro principal, e um agendamento ou uma assinatura SNS dispara a função.
- Não crie nada à mão com o prefixo `tfbox-test-`. O papel trata esses recursos como seus, e a limpeza os apaga.
