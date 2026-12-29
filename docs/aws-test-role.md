# Papel de teste na AWS

A CI do tfbox prova os módulos com apply real usando o papel `tfbox-ci-test-role`, assumido por OIDC. Ele está definido em [`infra/test-role/template.yaml`](../infra/test-role/template.yaml) e é aplicado com [`infra/test-role/apply.sh`](../infra/test-role/apply.sh), pelo agente ou pelo mantenedor.

## Aplicar e reaplicar

Aplique uma vez e reaplique quando mudar `infra/test-role/`, o que acontece quando um módulo exige um serviço ou uma permissão nova, e quando a VPC padrão da região dos testes for recriada. Essa mudança vai pela `feature/harness` ([passo 2 da entrega](delivery.md#2-entregar-antes-o-que-é-de-todas-as-specs)). O roteiro só aceita a ponta dela, ou a da `main` quando ela não existe: o papel é um só para todas as specs, e lido de outra branch ele perderia o que uma delas acabou de ganhar.

**O agente reaplica** do worktree da `feature/harness`, com o commit já no remoto e a sessão que o mantenedor abre com `aws login --profile tfbox`:

```bash
set -o pipefail; AWS_PROFILE=tfbox REF=$(git rev-parse HEAD) infra/test-role/apply.sh 2>&1 | sed -E 's/[0-9]{12}/<conta>/g'
```

Ele avisa antes, mostrando o diff de `infra/test-role/`. O `sed` deixa o ID da conta fora da conversa.

A cada aplicação, o roteiro lê da conta, em `ca-central-1`, a VPC padrão e as subnets dela, e as entrega à stack nos parâmetros `DefaultVpcId` e `DefaultSubnets`, para os IDs não irem ao repositório. Sem a VPC, ou sem subnet nela, ele para antes de aplicar. Se a VPC padrão for recriada, o papel recusa todo serviço ECS e toda função em rede até ser reaplicado. Uma subnet nova nela também só vale depois de reaplicar.

**O mantenedor aplica** pelo CloudShell. O roteiro vem de uma branch em que agentes escrevem e roda com credenciais de administrador, então leia antes e aplique exatamente o commit que leu:

1. Leia `infra/test-role/` no commit que vai aplicar. Numa reaplicação, leia o diff em [`main...feature/harness`](https://github.com/ThiagoPanini/tfbox/compare/main...feature/harness).
2. No CloudShell da conta, com um usuário que administre IAM e CloudFormation, leia a rede e mude a configuração do API Gateway, rode trocando `<sha>` por esse commit:

```bash
sha=<sha>; curl -fsSL https://raw.githubusercontent.com/ThiagoPanini/tfbox/$sha/infra/test-role/apply.sh | REF=$sha bash
```

O roteiro cria ou atualiza a stack `tfbox-ci-test-role`, registrada em `sa-east-1`, reaproveita o provedor OIDC do GitHub se a conta já tiver um e termina mostrando o ARN do papel e o comando `gh secret set` que o grava como `AWS_TEST_ROLE_ARN` no environment `aws-test`. Rode esse comando num terminal fora da sessão do agente, para o ARN não entrar na conversa.

A região da stack não é a dos testes. A stack só tem recursos do IAM, que é global, e mudá-la de região criaria uma segunda stack com os mesmos nomes. As regiões em que o papel age estão no template.

Depois da stack, o roteiro dá ao API Gateway, em `ca-central-1`, a role que ele usa para escrever os logs de uma REST API (`aws apigateway update-account`). É uma configuração da conta naquela região, que a stack não alcança, por viver em outra. A role é a `tfbox-ci-api-gateway-logs`, da mesma stack, e só o API Gateway a assume. Enquanto o IAM não a propaga, a AWS a recusa, e o roteiro repete o pedido a cada 20 segundos, por até 4 minutos. Se desistir, a stack fica aplicada: rode de novo.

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

### Service-linked role do API Gateway

O API Gateway usa uma role própria, `AWSServiceRoleForAPIGateway`, que a AWS cria com a primeira API, o primeiro domínio ou a primeira ponte para a rede privada (VPC link) da conta. O papel de teste também não pode criá-la. Se a conta nunca usou o API Gateway, ela precisa ser criada uma vez, antes do primeiro apply que cria um deles, por quem cria a do Elastic Load Balancing e com a mesma sessão:

```bash
AWS_PROFILE=tfbox aws iam get-role --role-name AWSServiceRoleForAPIGateway --query Role.RoleName
# só se a resposta for NoSuchEntity
AWS_PROFILE=tfbox aws iam create-service-linked-role --aws-service-name ops.apigateway.amazonaws.com --query Role.RoleName
```

As permissões dela também são fixadas pela AWS, e ela fica na conta: nem a stack nem a limpeza a apagam.

### Service-linked role do RDS

O RDS usa uma role própria, `AWSServiceRoleForRDS`, que a AWS cria com o primeiro banco da conta, se quem pede puder. O papel de teste não pode. Se a conta nunca teve um banco, ela precisa ser criada uma vez, antes do primeiro apply que cria um, por quem cria a do Elastic Load Balancing e com a mesma sessão:

```bash
AWS_PROFILE=tfbox aws iam get-role --role-name AWSServiceRoleForRDS --query Role.RoleName
# só se a resposta for NoSuchEntity
AWS_PROFILE=tfbox aws iam create-service-linked-role --aws-service-name rds.amazonaws.com --query Role.RoleName
```

As permissões dela também são fixadas pela AWS, e ela fica na conta: nem a stack nem a limpeza a apagam.

## Regras para exemplos e testes

O que foge disto recebe `AccessDenied`:

- A região é `ca-central-1`, que a CI entrega em `AWS_REGION`. Só fogem dela o Route 53 e o CloudFront, que são globais, o log de cada um, e a web ACL do CloudFront (`scope = "CLOUDFRONT"`) com as listas de IP dela, que a AWS só aceita em `us-east-1`.
- Todo nome começa com `tfbox-test-`, inclusive o que o módulo deriva: `<nome>-trigger`, e não `trigger-<nome>`. A exceção é o log group de uma web ACL, que é `aws-waf-logs-tfbox-test-*`, porque a AWS exige esse começo.
- Toda zona de teste do Route 53 começa com o prefixo e termina em `.test`, domínio reservado a testes, como em `"${var.name_prefix}basic.test"`. O papel só muda registro cujo nome casa com `*tfbox-test-*.test`, e não pede zona privada: a de um namespace é o Cloud Map que cria em nome dele.
- Um security group ou um alvo de escala não tem nome no ARN, só um identificador. Ele leva a tag `Name`, escrita assim, com um valor que começa com `tfbox-test-`. A tag vai na criação e não muda depois. Uma regra de security group não precisa de tag. Uma regra de entrada que leve alguma leva também a `Name` de teste, na própria criação, porque com tags no pedido a AWS confere a regra à parte do grupo. Uma regra de saída não leva tag: o papel não permite.
- Uma API, uma ponte para a rede privada, um certificado do ACM, um namespace e um serviço do Cloud Map também não têm nome no ARN, e levam a mesma tag `Name`, já na criação. O mesmo vale para uma REST API, um plano de uso, uma chave de cliente e um pool do Cognito. Um domínio de API leva as duas coisas: o nome dele começa com o prefixo, e ele é criado com a tag. No API Gateway e no Cloud Map, toda tag escrita vai com a `Name` junto, inclusive a de um estágio.
- No CloudFront, a distribuição, a origem em VPC, o KeyValueStore e a entrega de log levam a tag `Name`, já na criação. Uma função leva as duas coisas: o nome dela começa com o prefixo, e a criação dela também pede a tag. O resto leva o prefixo no nome: o controle de acesso, a política de cabeçalhos, o log group, que é `/aws/cloudfront/tfbox-test-*`, e a fonte e o destino da entrega.
- O nome de um namespace do Cloud Map termina em `.internal`, e não em `.test`: a zona privada dele é do Cloud Map e só sai junto com o namespace, e a limpeza tentaria apagar como sua uma zona terminada em `.test`.
- Um load balancer e um target group levam `name`, nunca `name_prefix`: no provider ele tem no máximo 6 caracteres, e o prefixo de teste não cabe.
- Roles, políticas e certificados de servidor não usam `path`.
- Toda role leva o permissions boundary `tfbox-ci-test-boundary`, cujo ARN a CI entrega em `TF_VAR_permissions_boundary_arn`.
- Só o EventBridge, o SNS, o API Gateway, o S3 e o Secrets Manager recebem permissão para invocar uma função, e o EventBridge só tem como alvo recursos de teste.
- Nenhum exemplo grava objeto num bucket. A trava de objetos só aparece no modo `GOVERNANCE`, por 1 dia e num bucket sem objetos. O modo `COMPLIANCE`, que ninguém desfaz, é recusado por `check:standard`.
- Um serviço ECS não tem IP público.
- Um load balancer é interno.
- Um banco do RDS não tem endereço público e é `db.t3.micro`, `db.t4g.micro` ou `db.t4g.small`. Um nó do Aurora também não tem, e é `db.serverless`, `db.r6g.large` ou `db.r5.large`. A lista de classes do papel é uma só: ele não nega a um banco as classes dos nós, mas os exemplos ficam nas menores, pelo custo. O exemplo de um banco ou de um cluster leva a `Name` de teste nas tags: sem ela, o papel não cria o security group dele.
- O certificado de um listener é um certificado de servidor do IAM (`aws_iam_server_certificate`). O do domínio de uma API é importado no ACM (`aws_acm_certificate`), porque o API Gateway só aceita certificado de lá.
- A rede é a VPC padrão da região, lida por data sources. Criam a própria rede só os exemplos do `vpc` e o `complete` do `api-gateway-rest`, que precisa de uma para o endpoint de `execute-api` de uma API privada.
- Nenhum exemplo põe serviço ECS, load balancer ou função numa rede nova. O serviço e a função, o IAM recusa.
- Todo recurso de rede leva a tag `Name`, já na criação, com um valor que começa com `tfbox-test-`: a VPC, as subnets, as tabelas de rota, o internet gateway, o Elastic IP, o NAT, os endpoints, o registro de conexões e o security group padrão de uma rede nova.

Três regras o IAM não cobra:

- **Nenhum exemplo inicia uma tarefa ECS.** O serviço pede zero tarefas, e a escala dele tem mínimo zero, porque com mínimo 1 o Application Auto Scaling iniciaria uma em segundos. A opção que exige uma tarefa fica fora do apply real, pelo motivo de fronteira de segurança do [padrão de módulo](module-standard.md#testes).
- **Nenhuma política de exemplo nega exclusão.** Uma política de bucket que nega `s3:DeleteBucket` ou `s3:DeleteObject*` a todos vale também para a limpeza, e o bucket fica na conta.
- **Nenhum exemplo guarda num segredo um valor que sirva para alguma coisa.** O papel lê o valor de todo segredo de teste, e o exemplo está num repositório público: o valor é inventado. A senha de um banco de teste é a exceção: o módulo a sorteia, e o banco vive minutos numa rede privada.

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

- acrescente `<serviço>:*` e o ARN com o prefixo `tfbox-test-` à declaração `TestResources`. O que só uma parte opcional de um módulo usa, ou não cabe mais na primeira política, vai na segunda, `TestRoleOptionalPolicy`, e o que é do API Gateway, do ACM ou do Cloud Map, na terceira, `TestRoleApiPolicy`. O que só uma REST API tem, com os clientes, as pilhas e os pools dela, fica em `TestRoleRestApiPolicy`. O que é das redes fica em `TestRoleNetworkPolicy`, o que é do CloudFront e do log dele, e o que é do AWS WAF, em `TestRoleCloudFrontPolicy`, o que é do Secrets Manager, em `TestRoleSecretsPolicy`, e o que é dos bancos, com os logs deles, em `TestRoleDatabasePolicy`;
- se o ARN só leva um identificador, confine pela tag `Name`, como nas declarações de security group: criar só com a tag no pedido, escrever tag só como parte da criação, e agir só sobre o que já a leva. Use uma declaração por tipo de recurso, porque a política permite todo par de ação e recurso de uma declaração;
- se o ARN só leva um identificador e o recurso não aceita condição por tag, como uma zona do Route 53, procure na referência de autorização uma condição sobre aquilo em que a ação mexe, como o nome do registro em `route53:ChangeResourceRecordSets`. Com `ForAllValues`, exija também `Null`, porque esse operador passa quando a chave não vem no pedido. O que nenhuma condição confina alcança a conta toda: libere só o que o módulo precisar e registre em ["Limites conhecidos"](#limites-conhecidos) o que fica ao alcance;
- acrescente à declaração `List` a ação de listagem de que a limpeza precisa;
- acrescente à declaração `DenyDataAccessInvocationAndNewKeys` as ações que leem dados ou executam código;
- ensine a limpeza, em `mise-tasks/ci/sweep`, a listar e apagar os recursos dele, com o caso em `mise-tasks/test/ci/sweep`, que roda sozinho com `mise run test:ci:sweep`.

`mise run check:test-role` mostra o tamanho de cada política. Ele recusa a que passa do limite do IAM, de 6144 caracteres sem contar espaços, e a que permite algo fora do prefixo, no nome ou na tag `Name`, sem exceção declarada. Listar passa em qualquer recurso, menos as distribuições do CloudFront (`cloudfront:ListDistributions*`). As exceções (`ALLOWED`) e as formas aceitas de confinar por uma condição, na tag `Name`, no nome do registro, na região, na VPC ou em quem faz o pedido (`ALLOWED_BY_CONDITION`), estão em `.cfn-lint/test_role_policy.py`, e acrescentar uma é mudar a fronteira de segurança. A exceção nova leva, em `mise-tasks/test/test-role`, o caso em que a forma mais larga é recusada, e `mise run test:test-role` o roda.

O CloudFormation aceita 51.200 bytes de um template sem um bucket, e o do papel escrito passa disso. O `apply.sh` envia o que o [`shrink.awk`](../infra/test-role/shrink.awk) escreve: sem as linhas que são só comentário ou vazias, e com um espaço por nível de indentação. Como o `apply.sh` roda sozinho, baixado por `curl`, ele baixa o programa do mesmo commit que o template. `mise run check:test-role` roda o mesmo programa, mostra o tamanho enviado, recusa o que passa do limite e recusa o template que seria lido de outro modo: um valor em várias linhas não pode ter linha vazia, linha que começa com `#` nem indentação própria.

## O que o papel pode e não pode

- Age sobre recursos `tfbox-test-*`, só em `ca-central-1` (o IAM é global), nos serviços SQS, SNS, DynamoDB, Lambda, CloudWatch, EventBridge, ECS, ECR, EC2, Application Auto Scaling, Elastic Load Balancing, S3, IAM, API Gateway, ACM, Cloud Map, CloudFront, RDS, Secrets Manager, AWS WAF, CloudFormation e Cognito. As exceções ao prefixo e à região são o Route 53, o CloudFront, o log dos dois e o AWS WAF, nos quatro itens seguintes.
- No Route 53, que é global e que o IAM avalia como `us-east-1`, cria, lê, marca com tag e apaga zonas públicas, liga o log de consultas delas e só muda registro cujo nome casa com `*tfbox-test-*.test`. Só cria zona privada por meio de um serviço da AWS (`aws:ViaAWSService`), como o Cloud Map faz com a de um namespace. Não muda o comentário, a recuperação acelerada nem o DNSSEC de uma zona, e não registra nem transfere domínio. O que ele alcança numa zona de verdade está em ["Limites conhecidos"](#zonas-do-route-53).
- No CloudWatch Logs em `us-east-1`, cria, altera e apaga os log groups `/aws/route53/tfbox-test-*` e `/aws/cloudfront/tfbox-test-*`, e as fontes e os destinos de entrega de log com o prefixo. Cria entregas de log entre uma fonte e um destino de teste, e só lê e apaga as que levam a tag de teste. Nessa região e em `ca-central-1`, cria, troca e apaga as políticas de recurso de log da conta. Em outra região, não age sobre logs.
- No CloudFront, que é global e que o IAM avalia como `us-east-1`, cria distribuições, origens em VPC, funções e KeyValueStores com a tag de teste. Numa função com o prefixo no nome, faz tudo menos rodá-la com `TestFunction`, que a política nega. Lê, muda e apaga as distribuições com a tag e liga o log delas. Das origens em VPC e dos KeyValueStores que a levam, lê e apaga. O ARN de um KeyValueStore leva um identificador, e não o nome: quem o confina é essa tag, e não o prefixo. Numa distribuição e numa origem em VPC, a tag só é escrita na criação. Cria controles de acesso e políticas de cabeçalhos com qualquer nome, e lê e apaga qualquer um, sem mudar nenhum. Não cria política de cache nem de pedido à origem, e não invalida o cache de uma distribuição. **Não lista distribuições**: a listagem mostra os cabeçalhos que cada uma manda às origens, onde costuma haver um segredo. O que ele alcança fora dos testes está em ["Limites conhecidos"](#cloudfront).
- No AWS WAF, em `ca-central-1` (escopo `REGIONAL`) e em `us-east-1` (escopo `CLOUDFRONT`, o único lugar em que a AWS guarda a web ACL de uma distribuição), cria, altera, marca com tag e apaga web ACLs e listas de IP `tfbox-test-*`, e liga e desliga as web ACLs nos Application Load Balancers de teste. Uma web ACL de teste pode citar os grupos de regras da AWS, que só o dono deles muda: além de os descrever, criar e mudar a web ACL é tudo o que o papel faz com eles. Cria e apaga os log groups `aws-waf-logs-tfbox-test-*` de `ca-central-1` e liga neles o log de uma web ACL `REGIONAL`. O de uma web ACL `CLOUDFRONT` ele não liga: a entrega pediria `logs:CreateLogDelivery` em `us-east-1`, que alcança as entregas de log de verdade da conta. Não cria grupo de regras próprio nem chave de CAPTCHA. Também não lê dados dos pedidos que passam por uma web ACL, nem por uma de teste: a política do CloudFront nega as amostras, os caminhos mais pedidos, os endereços que um limite segura e os eventos.
- O que não tem nome no ARN e aceita condição por tag é confinado pela tag `Name`: ele só cria com ela e só age sobre o que a leva. Não remove tags. Num security group, numa regra dele, num alvo de escala e num certificado, também não as altera depois da criação. No API Gateway e no Cloud Map, a AWS não distingue a tag da criação da posterior, e o que isso abre está nos [limites conhecidos](#limites-conhecidos).
- Não chama as APIs que leem mensagens, itens de tabela, eventos de log ou objetos de bucket, nem as que invocam função Lambda. As exceções são três: ler o valor de um segredo de teste e invocar a função que troca um deles, as duas no item seguinte, e invocar as funções `tfbox-test-*-agr-*`, da prova única do `api-gateway-rest`, que chama as APIs dele de verdade. Não cria chave KMS.
- No Secrets Manager, faz tudo com os segredos `tfbox-test-*` de `ca-central-1`, inclusive ler o valor deles, para um exemplo reler cada chave na versão dela, o mesmo pedido que o ECS faz, sem iniciar contêiner. Ler o valor de qualquer outro segredo é negado, mesmo que a política daquele segredo libere. Lista os segredos de toda a região, sem o valor. Invoca as funções `tfbox-test-*-ss-*`, porque o Secrets Manager só liga a troca automática se quem pede puder invocar a função. A réplica de um segredo de teste nasce em outra região por um pedido feito a `ca-central-1`, e o papel não ganha nada lá.
- No ECS, cria, altera e apaga clusters, serviços e task definitions. Não roda task avulsa, não inicia task, não abre sessão num contêiner e não cria serviço com IP público nem pelo Express Mode, que escolhe a rede sozinho. Um serviço só nasce, ou muda de rede, nas subnets da VPC padrão, e nunca sem dizer a subnet. Não cria task set.
- No Lambda, uma função em rede só entra na VPC padrão. Pelo boundary, a role de um teste cria e apaga interfaces de rede em `ca-central-1`, que a AWS exige da role de uma função em rede.
- Também pelo boundary, a role de um teste manda, lê e apaga mensagens nas filas `tfbox-test-*`: a prova única do `api-gateway-rest` põe uma mensagem na fila por uma API e a lê de volta. O papel, ele mesmo, continua sem ler mensagem.
- No ECR, cria e apaga repositórios e envia imagens. Não altera a política de um repositório, que o abriria a outra conta.
- No EC2, cria, altera e apaga redes: VPC, subnet, tabela de rota, rota, internet gateway, Elastic IP, NAT, endpoint, registro de conexões e security group, com as regras dele. Tudo nasce com a tag de teste, e ele só muda, apaga e constrói sobre o que a leva. Fora disso, põe a tag de teste num security group sem `Name` que não seja da VPC padrão, como o que nasce com uma VPC, e apaga interfaces de rede da VPC padrão, onde uma função deixa as dela. Lê a rede de toda a região. Não constrói subnet, tabela de rota, rota, NAT nem endpoint na VPC padrão, não associa um Elastic IP a uma interface e não cria instância.
- No Application Auto Scaling, registra e apaga alvos e políticas de escala. No CloudWatch, além dos log groups, cria e apaga alarmes, inclusive os que a AWS cria para o target tracking de um cluster de teste.
- No Elastic Load Balancing, cria, altera, marca com tag e apaga Application e Network Load Balancers, listeners, regras e target groups. Um listener e uma regra não têm nome próprio: o ARN deles leva o do load balancer, e é nele que a AWS confere a criação. Por isso ele não consegue criar nenhum dos dois num load balancer de fora dos testes.
- Não cria load balancer com endereço público. A negação vale para todo pedido que não diga que o load balancer é interno, porque sem isso a AWS o faz público.
- No S3, cria e apaga buckets, lê e escreve a política e as configurações deles, e lista e apaga objetos e versões. Não grava objeto, não põe trava num que exista e não lê o conteúdo de nenhum. Assim nenhum objeto travado prende um bucket na conta.
- No IAM, além de roles e políticas, envia, lê, marca com tag e apaga certificados de servidor. A chave privada entra no envio, e a AWS não a devolve.
- No API Gateway, cria APIs do `apigatewayv2` (HTTP e WebSocket), pontes para a rede privada e domínios. Muda e apaga as APIs e as pontes com a tag de teste, e os domínios cujo nome começa com o prefixo. Para o log de acesso, cria, muda e apaga entregas de log, só em `ca-central-1`. Um stage, uma ponte e um domínio nascem marcados, e a AWS confere isso à parte, em `apigateway:TagResource`, na coleção. Não chama API.
- Ainda no API Gateway, cria REST APIs, planos de uso e chaves de cliente com a tag de teste, e muda e apaga os que a levam. Domínios privados, com os mapeamentos e as associações, cria e apaga os de nome com o prefixo. Liga uma web ACL de teste a um estágio. Não testa uma rota nem um autorizador pela API do console (`DenyTestInvocations`), que chamaria o que está atrás, e não muda a configuração da conta na região, onde está a role de log.
- No CloudFormation, cria, altera e apaga pilhas `tfbox-test-*`, que agem com as permissões do próprio papel: ele não passa role a uma pilha. Pede recursos ao Cloud Control, que também age com essas permissões. Por meio dos dois, o papel só alcança o API Gateway: o que passa pelo CloudFormation (`aws:CalledVia`) é negado fora de `apigateway:*`. Sem isso, uma pilha passaria pelas negações que só valem para o pedido do próprio papel, como a da zona privada.
- No Cognito, cria pools com a tag de teste, e lê e apaga os que a levam. Lista os da região.
- No ACM, importa certificados com a tag de teste, e lê e apaga os que a levam. Lista e descreve todos os da região. Não pede certificado ao ACM, não exporta chave privada, só marca um certificado na importação e não reimporta um que existe, porque a reimportação não leva tags.
- No Cloud Map, cria namespaces de DNS privado e serviços de descoberta com a tag de teste, e muda e apaga os que a levam. Não registra nem tira instância: quem registra é o ECS, pela role dele. Lista as de um serviço, porque o provider as lista antes de apagar um serviço com `force_destroy`.
- Toda role que ele cria leva o boundary, que ele não consegue remover. As exceções são três service-linked roles, as únicas desse tipo que ele pode criar: a do ECS, a do Application Auto Scaling para o ECS e a das origens em VPC do CloudFront. As permissões delas são fixadas pela AWS, e só o serviço de cada uma a assume. A do [Elastic Load Balancing](#service-linked-role-do-elastic-load-balancing), a do [Contributor Insights do DynamoDB](#service-linked-role-do-contributor-insights-do-dynamodb), a do [API Gateway](#service-linked-role-do-api-gateway) e a do [RDS](#service-linked-role-do-rds) são criadas à parte. Só passa roles de teste, e só ao Lambda, às tarefas do ECS, ao API Gateway, ao S3, ao registro de conexões de uma rede e ao monitoramento do RDS.
- Não altera a si mesmo, as próprias políticas nem o boundary.
- Só é assumido por este repositório, pelo environment `aws-test`, que só aceita as branches `feature/*`.

**Nenhum contêiner de teste roda, mas não é o IAM que garante isso.** O IAM não limita quantas tarefas um serviço pede, e o auto scaling pode aumentá-las com a própria role. A garantia vem de duas coisas: os exemplos pedem zero tarefas, e uma tarefa de teste não teria IP público nem outra rota para a internet, de onde vem a imagem. O IAM cobra a rota: um serviço só vai às subnets da VPC padrão, que não tem NAT, endpoint nem IPv6. Sem a imagem, o contêiner não começa.

### Bancos do RDS

O módulo relê a senha que guarda com a permissão dos [segredos de teste](#secrets-manager): é a única leitura de dados que um banco pede, e a senha que o RDS guarda o papel não lê.

| Permite | Como fica confinado |
| --- | --- |
| Criar, mudar e apagar bancos, clusters, snapshots dos dois, assinaturas de aviso e grupos de subnets, opções e parâmetros, inclusive os de parâmetros de cluster | Pelo nome, `tfbox-test-*` |
| Criar e mudar um banco ou um cluster no grupo de opções padrão da AWS (`og:default:*`) | Ninguém muda esse grupo. É o que a AWS confere em quem não tem opções |
| Criar e mudar um nó no grupo de parâmetros padrão do Aurora (`pg:default.aurora-*`) | Ninguém muda esse grupo. O nó não tem um próprio |
| Criar, mudar e apagar log groups `/aws/rds/instance/tfbox-test-*` e `/aws/rds/cluster/tfbox-test-*`, inclusive a proteção deles | Pelo nome |
| Criar e marcar o segredo de uma senha gerida pelo RDS, `rds!db-*` e `rds!cluster-*` | Só quando o pedido vem de um serviço da AWS (`aws:ViaAWSService`). O nome não diz de que banco ou cluster é, mas o papel só alcança os de teste |
| Listar bancos, clusters, snapshots, grupos, assinaturas e bancos globais, que o provider consulta em toda leitura de um cluster | A região inteira, porque a AWS não aceita condição |
| Ler o catálogo da AWS: versões, famílias e classes por zona | Não diz nada da conta. Serve para perguntar o nome certo, em vez de adivinhar |

| Nega | Por quê |
| --- | --- |
| Criar ou restaurar um banco, ou um nó, com endereço público | `rds:PubliclyAccessible` |
| Criar ou restaurar um cluster sem VPC | Ele responderia na internet. `rds:VpcNetworkingEnabled` |
| Uma classe fora de `db.t3.micro`, `db.t4g.micro`, `db.t4g.small`, `db.serverless`, `db.r6g.large` e `db.r5.large` | Custo. As três últimas são dos nós do Aurora: a sem servidor e as duas fixas do menor tamanho fora da classe `t`, que a Data API recusa, com a `db.r5.large` de reserva. Só um cluster de três nós tem classe própria. A chave `rds:DatabaseClass` não vem nos pedidos dos grupos, daí o `Null` |
| Baixar logs, exportar e compartilhar snapshot, de banco ou de cluster, e ligar a auditoria em tempo real de um cluster | Leem dados ou os levam para fora |
| Passar uma role ao RDS | As métricas do sistema operacional e as roles de um banco ficam fora do apply real. Ligar as métricas pediria também um boundary que escrevesse no `RDSOSMetrics`, que a limpeza não apaga |

## Limpar sobras

Toda execução que aplica algum módulo termina com a limpeza, mesmo se falhar ou for cancelada. Ela apaga o que a execução criou e as sobras de qualquer outra, e reprova se algo restar. Enquanto ela não passa, a execução não vale como prova, e a seguinte aplica os mesmos módulos e limpa de novo.

Antes de mudar a limpeza, ou se ela reprovar, leia o comentário de abertura de `mise-tasks/ci/sweep`: ele diz o que conta como apagado, em que ordem tudo sai e o que a AWS recusa ou demora a soltar.

A limpeza não apaga o backup de sistema do DynamoDB. A AWS cria um quando uma tabela com backup contínuo é apagada, guarda-o por 35 dias, sem custo, e o apaga sozinha. Não é sobra.

Também não é sobra a interface de rede de uma função enquanto ela está em uso. A AWS a segura por vários minutos depois de apagar a função, e a limpeza não espera. Solta, a interface de uma função `tfbox-test-` é apagada, por esta execução ou por uma seguinte. Em uso, não reprova: não tem custo e não prende nada que a limpeza apague, porque as funções dos exemplos usam o security group padrão da VPC padrão.

O CloudFormation lê uma chave de cliente logo depois de a apagar. Como o papel só lê uma chave pela tag `Name`, às vezes o IAM já não acha a tag e nega a leitura, no lugar de a AWS responder que a chave não existe: a pilha fica em `DELETE_FAILED`, com a chave já apagada. A limpeza confere na listagem que a chave sumiu e apaga a pilha sem ela.

A limpeza também confere a VPC padrão e reprova se ela ganhou NAT, endpoint ou IPv6: é a saída que o papel supõe que não existe. Ela não apaga nada dali, porque não é dos testes. Tire a saída à mão, com a autorização do mantenedor, e rode o job de novo.

Uma execução que não aplica nada não toca a AWS, nem para limpar. Para limpar à mão, use qualquer branch `feature/` que esteja no remoto, porque só elas recebem credenciais. A limpeza espera a vez, atrás dos applies em andamento:

```bash
gh workflow run apply.yml --ref <branch>
```

## Limites conhecidos

O IAM não fecha estes pontos. Quem controla o código que roda numa branch `feature/` controla o que o papel faz.

- `ca-central-1` é reservada aos testes: **não crie nada nela**. Listagens não aceitam restrição por prefixo, e a limpeza depende delas, então o papel enxerga o que existir na região, inclusive as variáveis de ambiente das funções Lambda (`lambda:ListFunctions`) e das task definitions (`ecs:DescribeTaskDefinition`), e o nome de todo cluster, serviço, repositório, alarme, load balancer, target group, banco, snapshot e segredo, este com a descrição e as tags. Do Aurora, vê o nome de todo cluster, snapshot de cluster e grupo de parâmetros de cluster. Vê também, com as tags, as APIs, os domínios, as pontes, os certificados, os namespaces e os serviços do Cloud Map, com as instâncias deles, e o que está em [REST APIs e clientes](#rest-apis-e-clientes).
- **A VPC padrão não pode ganhar NAT, endpoint nem IPv6.** O internet gateway que ela já tem só atende quem tem IP público. Qualquer outra saída deixaria uma tarefa de teste puxar a imagem e rodar. Uma rede de teste pode ter saída, porque nenhum serviço vai para ela. A [limpeza](#limpar-sobras) reprova se a VPC padrão ganhar uma das três.
- Quem controla a branch pode pedir uma tarefa, no serviço ou no mínimo da escala. Ela ficaria sem rota e falharia ao puxar a imagem.
- Duas permissões só aceitam `*`. Desregistrar task definition (`ecs:DeregisterTaskDefinition`) alcançaria uma de fora dos testes. O token de login do ECR (`ecr:GetAuthorizationToken`) vale por 12 horas, mais que a sessão da CI, mas só abre o que a política já permite: os repositórios de teste.
- No Application Auto Scaling, a mesma ação cria e muda um alvo de escala, e a política não distingue os dois casos. O papel não registra sobre um alvo que tenha outro `Name`, mas poderia mudar os limites de um de fora que não tivesse essa tag. Adotá-lo, não: pela documentação, a tag do registro é só para a criação, e a ação que marca um alvo que já existe é negada. A política também não confere para qual serviço um alvo aponta, nem o que um alarme de teste aciona.
- Nenhuma ação que cria um listener ou uma regra é conferida contra o target group de destino, e a política não olha os security groups nem as subnets de um load balancer. Um load balancer de teste poderia encaminhar para um target group de fora dos testes, se a região tivesse um.
- O ARN de um bucket não leva a conta nem a região. O papel alcançaria um bucket `tfbox-test-*` de outra conta que o deixasse entrar. O nome também é único entre todas as contas: se alguém já o usa, a criação falha.
- O S3 pode chamar uma função de teste, e o IAM não exige `source_arn` em `lambda:AddPermission`: um exemplo que o omitisse abriria a função aos avisos de qualquer bucket, inclusive de outra conta.
- **Um banco de teste que já exista pode virar público:** `rds:PubliclyAccessible` não vale em `ModifyDBInstance`. Os security groups de teste e a falta de dados limitam o estrago. Também não está provado que a negação veja um pedido de criação que não diz se o banco é público: sem grupo de subnets, ou no grupo `default`, o RDS o faria público.
- **Um banco de teste que já exista pode crescer:** a AWS liga `rds:DatabaseClass` ao banco, e não está provado que numa mudança a chave traga a classe pedida, e não a atual.
- **Um cluster de teste que já exista pode sair da VPC:** `rds:VpcNetworkingEnabled` não vale em `ModifyDBCluster`. Só entraria nele quem tem um token do IAM, e não há dados.
- Num banco, o custo só é confinado pela classe, numa lista que é a mesma para um banco e para um nó do Aurora. A política não olha o tamanho nem o desempenho do disco, a segunda zona nem quantos bancos há.
- **Um cluster de teste pode pedir até 256 ACU**, cerca de US$ 36 por hora: nenhuma condição do IAM olha a capacidade. A limpeza o apaga no fim da execução.
- O IAM também não olha o modo de trava que um bucket dá por padrão aos objetos. Só o `check:standard` barra o `COMPLIANCE`. Como o papel não grava objeto, o estrago possível é um serviço da AWS entregar um log num bucket travado.
- O IAM é global: o papel lista todas as roles da conta, com a política de confiança de cada uma, todas as políticas e todos os certificados de servidor, sem a chave. A listagem do S3 também mostra o nome dos buckets de todas as regiões.
- Uma regra de teste do EventBridge pode casar com **qualquer evento do barramento padrão da região de teste** e entregá-lo a uma função de teste, que tem saída para a internet. O IAM não distingue regra agendada de regra por padrão de evento. Ao trocar de região, evite `us-east-1`, `us-east-2`, `us-west-2`, `eu-north-1` e `ap-southeast-2`, que recebem eventos globais, de login no console ou cópias do AWS Health.
- Nos próprios recursos de teste, as negações de leitura e invocação têm volta: uma política de fila ou de bucket libera a leitura a outro principal, e um agendamento, uma assinatura SNS ou uma rota de API dispara a função.
- Uma API tem endereço público. O papel não confere a autorização nem o destino de uma rota: quem controla a branch pode abrir uma função de teste a qualquer pessoa na internet e, por uma ponte, um load balancer interno ou um serviço do Cloud Map de fora dos testes, se a região tivesse um.
- A listagem do AWS WAF só aceita `*`: o papel vê o nome de toda web ACL e lista de IP de `ca-central-1` e de `us-east-1`.
- Para dizer qual web ACL um recurso tem, a AWS confere a leitura também contra um curinga de nome e de ID. Com ele, o papel pode ler a web ACL, com as regras, de um recurso de `ca-central-1` que não é de teste, se as outras permissões dele deixarem perguntar.
- O papel consegue apontar o log de uma web ACL de teste para qualquer log group `aws-waf-logs-*` de `ca-central-1`, inclusive um de fora dos testes. Nos testes isso não tem efeito, porque nenhum pedido passa por ela. Quem controla a branch poderia mandar pedidos por um load balancer de teste e gravar linhas nesse log group, sem ler nem apagar o que há nele. O AWS WAF também grava log em bucket do S3 e em stream do Firehose `aws-waf-logs-*`, e não está provado que o papel não consiga apontar para um de verdade que já aceite a entrega.
- Não crie nada à mão com o prefixo `tfbox-test-`, no nome ou na tag `Name`. O papel trata esses recursos como seus, e a limpeza os apaga.

### Zonas do Route 53

O ARN de uma zona só tem um identificador, e ela não aceita condição por tag. Só a mudança de registros é confinada, pelo nome deles. O resto vale para toda zona da conta:

| Pode | Não pode |
| --- | --- |
| Ler o nome, os registros e as tags de toda zona da conta | Criar, mudar ou apagar um registro real |
| Escrever e apagar tags de uma zona | Mudar o comentário, a recuperação acelerada ou o DNSSEC |
| Apagar uma zona que só tenha NS e SOA | Apagar uma zona com qualquer outro registro |
| Criar uma zona vazia com qualquer nome | Criar zona privada por pedido próprio |
| Criar, por meio do Cloud Map, uma zona privada com qualquer nome, que passa a responder por ele na VPC do namespace | |
| Ligar e desligar o log de consultas de uma zona | Registrar ou transferir domínio |
| Trocar políticas de log da conta em `us-east-1` e `ca-central-1` | Ler o conteúdo de um log |
| Ver o nome dos log groups de `us-east-1` | |

- **Toda zona de verdade precisa de um registro próprio**, além do NS e do SOA que a AWS cria. É o que impede o papel de apagá-la, e uma zona em uso já tem.
- **Não crie zona de verdade terminada em `.test`.** É o final do nome que separa um registro de teste de um real.

### API Gateway, ACM e Cloud Map

Com os três, o papel também alcança o que segue, em `ca-central-1`:

| Pode | Por quê |
| --- | --- |
| Pôr a tag de teste em qualquer API, domínio, ponte, plano de uso ou chave de cliente e, depois, mudar ou apagar uma API, das duas versões, um plano, uma chave ou uma ponte | `/tags/*` não tem chave de recurso. O domínio continua confinado pelo nome |
| Fazer o mesmo com um namespace ou um serviço do Cloud Map. A zona de um namespace sai com ele | `TagResource` só aceita `*` |
| Mudar ou apagar entregas de log e gravar políticas de log | As ações só aceitam `*` |
| Deixar uma API de outra conta chamar uma função de teste | O IAM não exige `source_arn` em `lambda:AddPermission` |

### REST APIs e clientes

Uma REST API, um plano de uso, uma chave de cliente e um pool do Cognito são confinados pela tag `Name`, e um domínio privado e uma pilha, pelo nome. O que o IAM não fecha, em `ca-central-1`:

- **O papel lê o valor de qualquer chave de cliente** da região: a listagem das chaves não aceita condição, e quem a pede pode pedir os valores. Não crie nessa região uma chave que valha alguma coisa.
- O Cloud Control não aceita recurso nem condição, e o papel pede a ele qualquer tipo de recurso, mas o que ele faz só chega ao API Gateway, como o de uma pilha. A AWS documenta que o CloudFormation aparece em `aws:CalledVia` e não diz com que nome o Cloud Control aparece: a negação lista `cloudformation.amazonaws.com` e `cloudcontrolapi.amazonaws.com`. O papel também vê o nome de toda pilha da região.
- O log de execução de uma REST API tem o nome que a AWS dá (`API-Gateway-Execution-Logs_<id>/<estágio>`): o papel cria e apaga o de qualquer API da região, sem ler o conteúdo.
- A listagem dos pools do Cognito só aceita `*`: o papel vê o nome de todo pool da região.
- A AWS nega `apigateway:SetWebACL` sob a condição da tag do estágio, e o ARN dele só leva um identificador. O papel liga uma web ACL de teste a **qualquer estágio de REST API** da região, e tira a web ACL de qualquer um.

### Redes

Uma rede nova é confinada pela tag `Name`. Com as redes, o papel também alcança o que segue, em `ca-central-1`:

| Pode | O que protege |
| --- | --- |
| Ver toda a rede da região | Nada disso vai para o log da CI, que é público |
| Dar nome de teste a um security group sem `Name`, o padrão de uma VPC ou outro, e então mudá-lo ou apagá-lo | A VPC padrão está fora. Numa rede de verdade nesta região, todo security group leva a tag `Name` |
| Apagar uma interface solta na VPC padrão | A região só tem testes |
| A role de um teste, pelo boundary, listar os nomes dos log groups e dos streams da região (`FindTheLogOfTheNetwork`) | A região só tem testes, e o boundary não dá a leitura dos eventos |
| Criar um endpoint, numa rede de teste, para um serviço de outra conta | Nada roda nessa rede |
| Deixar NAT, endereço e endpoint cobrando, se a limpeza falhar | A limpeza reprova até apagá-los |

### CloudFront

A distribuição, a origem em VPC, o KeyValueStore e a entrega de log são confinados pela tag `Name`, e a função, pelo nome. A criação de uma entrega é confinada pela fonte e pelo destino, que são de teste pelo nome: a AWS a negou sob a condição da tag. O resto alcança a conta:

| Pode | O que protege |
| --- | --- |
| Ler qualquer controle de acesso ou política de cabeçalhos da conta, e apagar um que nenhuma distribuição use | A AWS recusa apagar um em uso |
| Criar os dois com qualquer nome | A cota da conta, de 100 e de 20 |
| Ver o ARN e as tags do que está marcado em `us-east-1`, e o nome de toda função, KeyValueStore e origem em VPC | Nada disso vai para o log da CI, que é público |
| Criar a role que o CloudFront usa nas origens em VPC | As permissões dela são fixadas pela AWS |

- **Toda distribuição de verdade deve ter a tag `Name`**, com um valor que não comece com `tfbox-test-`. Hoje nada depende disso. Passa a depender se a AWS pedir, para a tag de teste ou para a primeira leitura, uma permissão mais larga, que alcançaria uma distribuição sem essa tag.
- As listagens de log só aceitam `*`: o papel vê toda entrega de log, fonte e destino de `ca-central-1` e de `us-east-1`, com o ARN da distribuição de onde o log sai.
- Uma distribuição de teste tem endereço público, e o papel não confere as origens dela. Por uma origem em VPC, quem controla a branch abriria um load balancer interno de fora dos testes, se a região tivesse um.
- A referência de autorização não mostra conferência no KeyValueStore quando uma função é ligada a ele. Se a AWS age assim, uma função de teste, ligada a uma distribuição de teste, lê de qualquer KeyValueStore da conta a chave cujo nome se saiba. `TestFunction`, que devolveria essa leitura sem distribuição nenhuma, é negada.

### Secrets Manager

Um segredo é confinado pelo prefixo. O que o IAM não fecha:

- A listagem só aceita `*`: o papel vê o nome, a descrição, as tags e a função de troca de todo segredo de `ca-central-1`, sem o valor.
- Uma política num segredo de teste libera a leitura dele a outro principal.
- O IAM não exige `source_arn` em `lambda:AddPermission`: um exemplo que o omitisse deixaria um segredo de outra conta chamar uma função de teste.
- A política não confere qual função troca um segredo de teste. Apontado para uma função de fora dos testes que já aceite o Secrets Manager, ele poderia chamá-la, se a região tivesse uma.
- A réplica vive numa região em que o papel não age e que ele não lista. Ela só sai por um pedido sobre o segredo original, que a AWS não apaga enquanto ela existir.
