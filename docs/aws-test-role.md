# Papel de teste na AWS

A CI do tfbox prova os módulos com apply real usando o papel `tfbox-ci-test-role`, assumido por OIDC. Ele está definido em [`infra/test-role/template.yaml`](../infra/test-role/template.yaml) e é aplicado com [`infra/test-role/apply.sh`](../infra/test-role/apply.sh), pelo agente ou pelo mantenedor.

## Aplicar e reaplicar

Aplique uma vez e reaplique quando mudar `infra/test-role/`, o que acontece quando um módulo exige um serviço ou uma permissão nova. Essa mudança vai pela `feature/harness` ([passo 2 da entrega](delivery.md#2-entregar-antes-o-que-é-de-todas-as-specs)). O roteiro só aceita a ponta dela, ou a da `main` quando ela não existe: o papel é um só para todas as specs, e lido de outra branch ele perderia o que uma delas acabou de ganhar.

**O agente reaplica** do worktree da `feature/harness`, com o commit já no remoto e a sessão que o mantenedor abre com `aws login --profile tfbox`:

```bash
set -o pipefail; AWS_PROFILE=tfbox REF=$(git rev-parse HEAD) infra/test-role/apply.sh 2>&1 | sed -E 's/[0-9]{12}/<conta>/g'
```

Ele avisa antes, mostrando o diff de `infra/test-role/`. O `sed` deixa o ID da conta fora da conversa.

**O mantenedor aplica** pelo CloudShell. O roteiro vem de uma branch em que agentes escrevem e roda com credenciais de administrador, então leia antes e aplique exatamente o commit que leu:

1. Leia `infra/test-role/` no commit que vai aplicar. Numa reaplicação, leia o diff em [`main...feature/harness`](https://github.com/ThiagoPanini/tfbox/compare/main...feature/harness).
2. No CloudShell da conta, com um usuário que administre IAM e CloudFormation, rode trocando `<sha>` por esse commit:

```bash
sha=<sha>; curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/$sha/infra/test-role/apply.sh | REF=$sha bash
```

O roteiro cria ou atualiza a stack `tfbox-ci-test-role`, registrada em `sa-east-1`, reaproveita o provedor OIDC do GitHub se a conta já tiver um e termina mostrando o ARN do papel e o comando `gh secret set` que o grava como `AWS_TEST_ROLE_ARN` no environment `aws-test`. Rode esse comando num terminal fora da sessão do agente, para o ARN não entrar na conversa.

A região da stack não é a dos testes. A stack só tem recursos do IAM, que é global, e mudá-la de região criaria uma segunda stack com os mesmos nomes. As regiões em que o papel age estão no template.

Rodar de novo sem mudança não altera nada.

### Service-linked role do Elastic Load Balancing

O Elastic Load Balancing usa uma role própria, `AWSServiceRoleForElasticLoadBalancing`, que a AWS cria com o primeiro load balancer da conta. O papel de teste não pode criá-la. Se a conta nunca teve um load balancer, ela precisa ser criada uma vez, antes do primeiro apply que cria um. Quem cria é o mantenedor, ou o agente a pedido dele, com a sessão da reaplicação:

```bash
AWS_PROFILE=tfbox aws iam get-role --role-name AWSServiceRoleForElasticLoadBalancing --query Role.RoleName
# só se a resposta for NoSuchEntity
AWS_PROFILE=tfbox aws iam create-service-linked-role --aws-service-name elasticloadbalancing.amazonaws.com --query Role.RoleName
```

As permissões dela são fixadas pela AWS, e ela fica na conta: nem a stack nem a limpeza a apagam.

### Service-linked role do Contributor Insights do DynamoDB

O Contributor Insights do DynamoDB cria as regras dele no CloudWatch por uma role própria, `AWSServiceRoleForDynamoDBCloudWatchContributorInsights`, que a AWS cria quando ele é ligado pela primeira vez na conta. O papel de teste também não pode criá-la. Se a conta nunca o usou, ela precisa ser criada uma vez, antes do primeiro apply que o liga, por quem cria a do Elastic Load Balancing e com a mesma sessão:

```bash
AWS_PROFILE=tfbox aws iam get-role --role-name AWSServiceRoleForDynamoDBCloudWatchContributorInsights --query Role.RoleName
# só se a resposta for NoSuchEntity
AWS_PROFILE=tfbox aws iam create-service-linked-role --aws-service-name contributorinsights.dynamodb.amazonaws.com --query Role.RoleName
```

As permissões dela também são fixadas pela AWS, e ela fica na conta: nem a stack nem a limpeza a apagam.

## Regras para exemplos e testes

O que foge disto recebe `AccessDenied`:

- A região é `ca-central-1`, que a CI entrega em `AWS_REGION`. Só fogem dela o Route 53, que é global, e o log das consultas dele, que a AWS só aceita em `us-east-1`.
- Todo nome começa com `tfbox-test-`, inclusive o que o módulo deriva: `<nome>-trigger`, e não `trigger-<nome>`.
- Toda zona de teste do Route 53 começa com o prefixo e termina em `.test`, domínio reservado a testes, como em `"${var.name_prefix}basic.test"`. O papel só muda registro cujo nome casa com `*tfbox-test-*.test`, e não cria zona privada.
- Um security group ou um alvo de escala não tem nome no ARN, só um identificador. Ele leva a tag `Name`, escrita assim, com um valor que começa com `tfbox-test-`. A tag vai na criação e não muda depois. Regra de security group não leva tag.
- Um load balancer e um target group levam `name`, nunca `name_prefix`: no provider ele tem no máximo 6 caracteres, e o prefixo de teste não cabe.
- Roles, políticas e certificados de servidor não usam `path`.
- Toda role leva o permissions boundary `tfbox-ci-test-boundary`, cujo ARN a CI entrega em `TF_VAR_permissions_boundary_arn`.
- Só o EventBridge e o SNS recebem permissão para invocar uma função, e o EventBridge só tem como alvo recursos de teste.
- Um serviço ECS não tem IP público.
- Um load balancer é interno.
- O certificado de um listener é um certificado de servidor do IAM (`aws_iam_server_certificate`), não um do ACM.
- A rede é a VPC padrão da região, lida por data sources.

Uma regra o IAM não cobra: **nenhum exemplo inicia uma tarefa ECS**. O serviço pede zero tarefas, e a escala dele tem mínimo zero, porque com mínimo 1 o Application Auto Scaling iniciaria uma em segundos. A opção que exige uma tarefa fica fora do apply real, pelo motivo de fronteira de segurança do [padrão de módulo](module-standard.md#testes).

## Pedir uma permissão nova

Se a CI falhar com `AccessDenied`, a correção é no template, pela `feature/harness`, nunca no teste.

Antes de escrever a permissão, confira as fontes:

- **Referência de autorização**, em `https://servicereference.us-east-1.amazonaws.com/v1/<serviço>/<serviço>.json`: uma ação sem `Resources` só aceita `Resource: "*"`, e `ActionConditionKeys` lista as condições que ela aceita.
- **Código do provider AWS**: mostra o que um recurso chama de fato, inclusive em outro serviço (a tabela DynamoDB consulta o KMS). As chamadas se dividem entre o arquivo do recurso, o `tags_gen.go` e, nos serviços que o têm, o `find.go`:

  ```bash
  gh api 'repos/hashicorp/terraform-provider-aws/contents/internal/service/<serviço>/<recurso>.go?ref=v<versão>' -H 'Accept: application/vnd.github.raw'
  ```

- **Documentação da AWS**: troque `.html` por `.md` na URL da página. As páginas de cada guia estão no `llms.txt` dele, como em `https://docs.aws.amazon.com/AmazonECS/latest/developerguide/llms.txt`.

Para um serviço novo:

- acrescente `<serviço>:*` e o ARN com o prefixo `tfbox-test-` à declaração `TestResources`. O que só uma parte opcional de um módulo usa, ou não cabe mais na primeira política, vai na segunda, `TestRoleOptionalPolicy`;
- se o ARN só leva um identificador, confine pela tag `Name`, como nas declarações de security group: criar só com a tag no pedido, escrever tag só como parte da criação, e agir só sobre o que já a leva. Use uma declaração por tipo de recurso, porque a política permite todo par de ação e recurso de uma declaração;
- se o ARN só leva um identificador e o recurso não aceita condição por tag, como uma zona do Route 53, procure na referência de autorização uma condição sobre aquilo em que a ação mexe, como o nome do registro em `route53:ChangeResourceRecordSets`. Com `ForAllValues`, exija também `Null`, porque esse operador passa quando a chave não vem no pedido. O que nenhuma condição confina alcança a conta toda: libere só o que o módulo precisar e registre em ["Limites conhecidos"](#limites-conhecidos) o que fica ao alcance;
- acrescente à declaração `List` a ação de listagem de que a limpeza precisa;
- acrescente à declaração `DenyDataAccessInvocationAndNewKeys` as ações que leem dados ou executam código;
- ensine a limpeza, em `mise-tasks/ci/sweep`, a listar e apagar os recursos dele, com o caso em `mise-tasks/test/ci/sweep`, que roda sozinho com `mise run test:ci:sweep`.

`mise run check:test-role` mostra o tamanho de cada política. Ele recusa a que passa do limite do IAM, de 6144 caracteres sem contar espaços, e a que permite algo fora do prefixo, no nome ou na tag `Name`, sem exceção declarada. As exceções (`ALLOWED`) e as formas aceitas de confinar por uma condição, na tag `Name` ou no nome do registro (`ALLOWED_BY_CONDITION`), estão em `.cfn-lint/test_role_policy.py`, e acrescentar uma é mudar a fronteira de segurança.

## O que o papel pode e não pode

- Age sobre recursos `tfbox-test-*`, só em `ca-central-1` (o IAM é global), nos serviços SQS, SNS, DynamoDB, Lambda, CloudWatch, EventBridge, ECS, ECR, EC2, Application Auto Scaling, Elastic Load Balancing, S3 e IAM. As exceções ao prefixo e à região são o Route 53 e o log de consultas dele, nos dois itens seguintes.
- No Route 53, que é global e que o IAM avalia como `us-east-1`, cria, lê, marca com tag e apaga zonas públicas, liga o log de consultas delas e só muda registro cujo nome casa com `*tfbox-test-*.test`. Não cria zona privada, não muda o comentário, a recuperação acelerada nem o DNSSEC de uma zona, e não registra nem transfere domínio. O que ele alcança numa zona de verdade está em ["Limites conhecidos"](#zonas-do-route-53).
- No CloudWatch Logs em `us-east-1`, cria, altera e apaga os log groups `/aws/route53/tfbox-test-*`. Nessa região e em `ca-central-1`, cria, troca e apaga as políticas de recurso de log da conta. Em outra região, não age sobre logs.
- O que não tem nome no ARN e aceita condição por tag é confinado pela tag `Name`: ele só cria com ela, só age sobre o que a leva e, depois da criação, não altera nem remove tags.
- Não chama as APIs que leem mensagens, itens de tabela, eventos de log ou objetos de bucket, nem as que invocam função. Não cria chave KMS.
- No ECS, cria, altera e apaga clusters, serviços e task definitions. Não roda task avulsa, não inicia task, não abre sessão num contêiner e não cria serviço com IP público nem pelo Express Mode, que escolhe a rede sozinho.
- No ECR, cria e apaga repositórios e envia imagens. Não altera a política de um repositório, que o abriria a outra conta.
- No EC2, cria e apaga security groups e escreve as regras deles. Do resto da rede, só lê: não cria VPC, subnet, rota, gateway, NAT nem endpoint.
- No Application Auto Scaling, registra e apaga alvos e políticas de escala. No CloudWatch, além dos log groups, cria e apaga alarmes, inclusive os que a AWS cria para o target tracking de um cluster de teste.
- No Elastic Load Balancing, cria, altera, marca com tag e apaga Application e Network Load Balancers, listeners, regras e target groups. Um listener e uma regra não têm nome próprio: o ARN deles leva o do load balancer, e é nele que a AWS confere a criação. Por isso ele não consegue criar nenhum dos dois num load balancer de fora dos testes.
- Não cria load balancer com endereço público. A negação vale para todo pedido que não diga que o load balancer é interno, porque sem isso a AWS o faz público.
- No S3, cria e apaga buckets, lê e escreve a política e as configurações deles, e grava, lista e apaga objetos e versões. Não lê o conteúdo de um objeto.
- No IAM, além de roles e políticas, envia, lê, marca com tag e apaga certificados de servidor. A chave privada entra no envio, e a AWS não a devolve. No ACM, não faz nada: o ARN de um certificado de lá é um identificador aleatório, e o papel alcançaria os que não são de teste.
- Toda role que ele cria leva o boundary, que ele não consegue remover. As exceções são duas service-linked roles, as únicas desse tipo que ele pode criar: a do ECS e a do Application Auto Scaling para o ECS. As permissões delas são fixadas pela AWS, e só o serviço de cada uma a assume. A do [Elastic Load Balancing](#service-linked-role-do-elastic-load-balancing) e a do [Contributor Insights do DynamoDB](#service-linked-role-do-contributor-insights-do-dynamodb) são criadas à parte. Só passa roles de teste, e só ao Lambda e às tarefas do ECS.
- Não altera a si mesmo, as próprias políticas nem o boundary.
- Só é assumido por este repositório, pelo environment `aws-test`, que só aceita as branches `feature/*`.

**Nenhum contêiner de teste roda, mas não é o IAM que garante isso.** O IAM não limita quantas tarefas um serviço pede, e o auto scaling pode aumentá-las com a própria role. A garantia vem de duas coisas: os exemplos pedem zero tarefas, e uma tarefa de teste não teria IP público nem outra rota para a internet, de onde vem a imagem. Sem a imagem, o contêiner não começa.

## Limpar sobras

Toda execução que aplica algum módulo termina com a limpeza, mesmo se falhar ou for cancelada. Ela apaga o que a execução criou e as sobras de qualquer outra, e reprova se algo restar. Enquanto ela não passa, a execução não vale como prova, e a seguinte aplica os mesmos módulos e limpa de novo.

Antes de mudar a limpeza, ou se ela reprovar, leia o comentário de abertura de `mise-tasks/ci/sweep`: ele diz o que conta como apagado, em que ordem tudo sai e o que a AWS recusa ou demora a soltar.

A limpeza não apaga o backup de sistema do DynamoDB. A AWS cria um quando uma tabela com backup contínuo é apagada, guarda-o por 35 dias, sem custo, e o apaga sozinha. Não é sobra.

Uma execução que não aplica nada não toca a AWS, nem para limpar. Para limpar à mão, use qualquer branch `feature/` que esteja no remoto, porque só elas recebem credenciais. A limpeza espera a vez, atrás dos applies em andamento:

```bash
gh workflow run apply.yml --ref <branch>
```

## Limites conhecidos

O IAM não fecha estes pontos. Quem controla o código que roda numa branch `feature/` controla o que o papel faz.

- `ca-central-1` é reservada aos testes: **não crie nada nela**. Listagens não aceitam restrição por prefixo, e a limpeza depende delas, então o papel enxerga o que existir na região, inclusive as variáveis de ambiente das funções Lambda (`lambda:ListFunctions`) e das task definitions (`ecs:DescribeTaskDefinition`), e o nome de todo cluster, serviço, repositório, alarme, load balancer e target group.
- **A região não pode ganhar NAT, gateway nem endpoint de VPC.** O internet gateway que a VPC padrão já tem só atende quem tem IP público. Qualquer outra saída deixaria uma tarefa de teste puxar a imagem e rodar.
- Quem controla a branch pode pedir uma tarefa, no serviço ou no mínimo da escala. Ela ficaria sem rota e falharia ao puxar a imagem.
- Duas permissões só aceitam `*`. Desregistrar task definition (`ecs:DeregisterTaskDefinition`) alcançaria uma de fora dos testes. O token de login do ECR (`ecr:GetAuthorizationToken`) vale por 12 horas, mais que a sessão da CI, mas só abre o que a política já permite: os repositórios de teste.
- No Application Auto Scaling, a mesma ação cria e muda um alvo de escala, e a política não distingue os dois casos. O papel não registra sobre um alvo que tenha outro `Name`, mas poderia mudar os limites de um de fora que não tivesse essa tag. Adotá-lo, não: pela documentação, a tag do registro é só para a criação, e a ação que marca um alvo que já existe é negada. A política também não confere para qual serviço um alvo aponta, nem o que um alarme de teste aciona.
- Nenhuma ação que cria um listener ou uma regra é conferida contra o target group de destino, e a política não olha os security groups nem as subnets de um load balancer. Um load balancer de teste poderia encaminhar para um target group de fora dos testes, se a região tivesse um.
- O ARN de um bucket não leva a conta nem a região. O papel alcançaria um bucket `tfbox-test-*` de outra conta que o deixasse entrar. O nome também é único entre todas as contas: se alguém já o usa, a criação falha.
- O IAM é global: o papel lista todas as roles da conta, com a política de confiança de cada uma, todas as políticas e todos os certificados de servidor, sem a chave. A listagem do S3 também mostra o nome dos buckets de todas as regiões.
- Uma regra de teste do EventBridge pode casar com **qualquer evento do barramento padrão da região de teste** e entregá-lo a uma função de teste, que tem saída para a internet. O IAM não distingue regra agendada de regra por padrão de evento. Ao trocar de região, evite `us-east-1`, `us-east-2`, `us-west-2`, `eu-north-1` e `ap-southeast-2`, que recebem eventos globais, de login no console ou cópias do AWS Health.
- Nos próprios recursos de teste, as negações de leitura e invocação têm volta: uma política de fila ou de bucket libera a leitura a outro principal, e um agendamento ou uma assinatura SNS dispara a função.
- Não crie nada à mão com o prefixo `tfbox-test-`. O papel trata esses recursos como seus, e a limpeza os apaga.

### Zonas do Route 53

O ARN de uma zona só tem um identificador, e ela não aceita condição por tag. Só a mudança de registros é confinada, pelo nome deles. O resto vale para toda zona da conta:

| Pode | Não pode |
| --- | --- |
| Ler os registros e as tags de toda zona da conta | Criar, mudar ou apagar um registro real |
| Escrever e apagar tags de uma zona | Mudar o comentário, a recuperação acelerada ou o DNSSEC |
| Apagar uma zona que só tenha NS e SOA | Apagar uma zona com qualquer outro registro |
| Criar uma zona vazia com qualquer nome | Criar zona privada |
| Ligar e desligar o log de consultas de uma zona | Registrar ou transferir domínio |
| Trocar políticas de log da conta em `us-east-1` e `ca-central-1` | Ler o conteúdo de um log |
| Ver o nome dos log groups de `us-east-1` | |

- **Toda zona de verdade precisa de um registro próprio**, além do NS e do SOA que a AWS cria. É o que impede o papel de apagá-la, e uma zona em uso já tem.
- **Não crie zona de verdade terminada em `.test`.** É o final do nome que separa um registro de teste de um real.
