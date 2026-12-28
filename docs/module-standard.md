# Padrão de módulo

Todo módulo sob `modules/aws/` segue estas dez regras. O módulo está pronto quando o gate fica verde e as partes marcadas como **revisão** foram conferidas:

```bash
mise run check modules/aws/<módulo>
```

Cada regra termina com quem a cobra. O módulo de referência é [`modules/aws/sqs-queue`](../modules/aws/sqs-queue): copie a [forma dele](#módulo-de-referência). `tests/gate/module` só existe para provar os checks.

## Regras

1. **Estrutura.** Cada módulo vive em `modules/aws/<módulo>/`, sem README:

   ```text
   main.tf  variables.tf  outputs.tf  versions.tf
   examples/basic/     main.tf  variables.tf  outputs.tf  versions.tf
   examples/complete/  main.tf  variables.tf  outputs.tf  versions.tf
   tests/unit.tftest.hcl, ou um arquivo por assunto
   tests/plans.py, se o módulo contorna o provider ou promete mudar sem recriar
   ```

   Outros arquivos `.tf` agrupam recursos por assunto, como no guia de estilo da HashiCorp. Um valor local fica no topo do arquivo que o usa ou, se mais de um o usa, em `locals.tf`. Um data source segue a mesma regra, com `data.tf`. Assim cada um só pode estar em dois lugares, e nenhum outro arquivo tem só valores locais. Um data source nunca fica dentro de um bloco `check`: o Terraform o relê a cada `apply`, e todo `plan` mostraria mudança.

   Os exemplos são só esses dois, aplicáveis sem edição, e todo nome de recurso neles começa com a variável `name_prefix`. Os testes estão descritos [abaixo](#testes).
   Cobrado por `check:standard`, `check:lint` e `check:example`.

2. **Documentação no código.** O `main.tf` abre com um único comentário `/** ... */`, que diz o que o módulo cria, as decisões de desenho e as ressalvas. Ele vira a introdução do módulo na Wiki, no meio da página, então não começa com título (`# ...`). Fora dele só há comentários `#`, e nenhum arquivo tem cabeçalho.
   Cobrado por `check:standard`; o conteúdo, por revisão.

3. **Um recurso principal.** O módulo cria um recurso principal e tudo o que é preciso para entregá-lo. O que nasce e some com ele é opção do módulo dele. O que tem dono ou ciclo de vida próprio é outro módulo, mesmo que seja do mesmo serviço da AWS. Composição de vários recursos principais não pertence a este repositório.
   O nome do módulo diz o que uma chamada entrega, com o serviço na frente quando o nome sozinho não o identifica: `sqs-queue` e `route53-zone`, mas `load-balancer` e `api-gateway`. O serviço sozinho, como `sqs` ou `route53`, não diz o que a chamada cria.
   Cobrado por revisão.

4. **Uma instância por chamada.** Quem quer várias usa `for_each` no bloco `module`. O módulo não recebe lista de instâncias nem configura provider, o que impediria o `for_each`.
   O bloco `provider` é cobrado por `check:standard`; o resto, por revisão.

5. **Seguro por padrão.** Criptografia ligada, retenção finita, acesso mínimo. Quem precisa do contrário desliga de forma explícita, por uma variável.
   Um segredo nunca vai para o state: ele passa por argumento write-only e valor `ephemeral`, como a senha do `rds-instance`.
   Uma regra que apaga dados exige o escopo escrito, como em `lifecycle_rules` do `s3-bucket`: o Terraform descarta em silêncio um atributo desconhecido de um objeto, e um filtro com erro de digitação valeria para tudo.
   Severidade alta ou crítica é cobrada por `check:security`, no módulo e com os valores de cada exemplo; o resto, por revisão. Quando o argumento vale `null`, o comportamento do Trivy varia por check: uns acusam, outros não. E ele não examina um recurso ligado a outro que vem de fora do módulo, como um listener num load balancer recebido por ARN. Também não vê um recurso cujo `for_each` tem a chave vinda de um data source, como a zona num exemplo. Por isso o teste unitário confere cada default seguro, com ou sem um check do Trivy para ele. O Trivy também não lê política que vem de `file()` ou `templatefile()`, nem acusa `Action: "*"` em `Resource: "*"`: essas são conferidas por revisão. Exceções seguem a [forma abaixo](#exceções), e a que fica acima de um bloco `module` vale só para aquela chamada.

6. **Sub-recurso opcional é um objeto.** Uma única variável do tipo `object`, que vale `null` quando o sub-recurso está desligado. Não há booleano `create_*` com uma família de variáveis prefixadas.
   `try()` não serve no filtro de um `for_each` nem num `count`: quando o que ele devolve tem um atributo ainda desconhecido, como o ID de um recurso criado no mesmo `apply`, o resultado inteiro fica desconhecido, e o `plan` falha. O filtro compara nível por nível, como em `i.load_balancer == null ? false : i.load_balancer.security_group != null`.
   Cobrado por revisão.

7. **Nada é gravado entre os arquivos de quem chama.** O módulo pode ler arquivos de quem o chama. Um artefato de que o módulo precisa só pode ser gravado em `.terraform`, no diretório raiz de quem chama ou no do próprio módulo. Shell só é permitido para construir o artefato que o recurso principal exige, quando não há caminho declarativo, e numa lista fechada de módulos, cada um com decisão registrada: `lambda-layer` ([ADR-0004](adr/0004-local-build-in-lambda-layer.md)) e `ecs-service` ([ADR-0006](adr/0006-image-build-in-ecs-service.md)). Neles usa-se `terraform_data`, o comentário de abertura documenta o que a máquina precisa ter e o segundo `plan` do [apply real](#apply-real) prova a idempotência. O gate do módulo não roda o script do `ecs-service`: quem o prova é `mise run test:ci`, com um Docker falso.
   O shell é cobrado por `check:standard`. Os providers que gravam arquivos ou executam comandos (`local`, `null`, `external`) não estão disponíveis, o que é cobrado por `check:unit`. O resto, por revisão.

8. **Nome e tags passam sem transformação.** A convenção de nomes é de quem consome. Só se acrescenta o sufixo que a AWS exige, como `.fifo`. Todo nome que o módulo deriva começa com o nome do recurso principal (`<nome>-trigger`, nunca `trigger-<nome>`), e o teste unitário confere isso, comparando o nome inteiro ou, no mínimo, com `startswith`: o [papel de teste](aws-test-role.md#regras-para-exemplos-e-testes) nega o que foge do prefixo. A ressalva é o log group, que leva o prefixo do serviço da AWS antes do nome, como `/aws/lambda/<nome>` e `/ecs/<nome>`: é o nome que a própria AWS usa. Um recurso sem nome próprio, como os de rede, leva o nome recebido na tag `Name`, e a que vier em `tags` não vale.
   Cobrado por revisão.

9. **Interface descrita e testada.** Toda variável e todo output têm descrição, e toda variável tem tipo. Cada bloco `validation` tem um `run` próprio que espera a falha dele (`expect_failures`) e não viola nenhum outro. Se a condição junta partes com `&&` ou `||`, cada parte tem um `run` que muda de resposta sem ela: uma faixa pede um valor abaixo do mínimo e outro acima do máximo.
   Avaliar uma condição sobre `null` é erro, então a de um objeto opcional começa com `<objeto> == null ? true :`. Depois disso, a de um atributo opcional vai em `try(<condição>, true)`, e a de um obrigatório, em `try(<condição>, false)` ou `can(regex(...))`, que recusam o `null` com a mensagem da validação. Ele chega de um output ou de uma variável sem valor, e `try(<condição>, true)` o aceitaria.
   Uma `validation` também cria dependência: o que lê a variável passa a esperar por tudo o que a condição dela cita. Se isso inclui um valor de um vizinho, como o ARN da função que recebe de volta a URL da API, pode fechar um ciclo.
   Cobrado por `check:lint`, `check:standard` e `check:validations`; o ciclo, por revisão.

10. **Versões sem teto.** `required_version = ">= 1.15"` e provider AWS `">= 6.0"`, ou um piso maior dentro da 6 se o módulo usa algo que a 6.0 não tem. Outros providers também só declaram piso. Tudo fica no `versions.tf`.
    Cobrado por `check:standard`, `check:lint` e `check:unit`. O piso do Terraform é declarado, e não testado: tudo roda só na versão do `mise.toml`. Que o módulo não usa um recurso da linguagem mais novo que a 1.15, por revisão.

Declaração sem uso, provider usado e não declarado e formatação fora do padrão também barram o módulo (`check:lint` e `check:format`).

## Módulo de referência

O que `modules/aws/sqs-queue` resolve e nenhum check cobra:

- **`null` tem um só sentido, "desligado".** Vale num objeto opcional e num ARN opcional, como o do permissions boundary. Nas outras variáveis com default, `nullable = false` faz o `null` de quem repassa variáveis cair no default, e não no default da AWS. A exceção é a opção em que o módulo precisa distinguir "não informada" do default: nela, `null` quer dizer "não informada". É o caso da que só existe num dos tipos do recurso, como `idle_timeout` e `cross_zone` no `load-balancer`, para ser recusada no outro tipo, e da que tem o default decidido por outra opção, como `execute_api_endpoint` no `api-gateway`, que fecha o endereço original quando há `domain` e o mantém quando não há. A outra é a `region` do `acm-certificate`, que é o argumento do provider: `null` é a região dele.
- **Documento opcional vai num objeto** (`{ json, file }`), e o obrigatório é uma string. O `count` que liga o recurso compara a variável com `null`, e o Terraform recusa o `plan` quando essa comparação só se resolve no apply, como a de um documento que cita o ARN de um recurso ainda não criado. O objeto é conhecido mesmo quando o conteúdo dele não é.
- **Desligar um default seguro é um atributo com nome** (`encryption = { enabled = false }`), nunca um `null`, que poderia vir de um descuido.
- **Os atributos de um objeto são descritos na `description` da variável**, um por item de lista. É o que a Wiki mostra.
- **A mensagem de validação diz o caminho do atributo e os valores aceitos.**
- **Política que cita o recurso fica num recurso separado** (`aws_sqs_queue_policy`), e não no argumento do recurso principal. Assim quem chama pode usar o ARN que o módulo devolve sem criar um ciclo, e desligar a política a remove de fato.

Quatro casos que ele não tem. O `s3-bucket` resolve os dois primeiros, o `rds-instance`, o terceiro, e o `rds-aurora`, o último:

- **Quem precisa esperar o recurso ficar pronto usa um output próprio, `ready`.** O ARN e o nome que a política de um vizinho cita, quando o recurso também espera por essa política, não levam `depends_on`: a espera fecharia um ciclo.
- **Políticas de vários donos se somam em HCL** (`jsondecode` e `jsonencode`), e não com `source_policy_documents` do `aws_iam_policy_document`, que apaga em silêncio uma condição numérica. Uma negação que só tinha essa condição passa a negar tudo.
- **Um recurso que guarda dados não é recriado por uma mudança na chamada.** Ignore a diferença (`ignore_changes`) e recuse-a numa `postcondition`, com caso em `tests/plans.py`.
- **Quando a AWS protege só parte do que o módulo cria, uma trava cobre o resto**: um recurso protegido contra exclusão que depende de todos os outros, e que o Terraform por isso apaga primeiro. O `tests/plans.py` o aponta em `DELETED_FIRST`, e o `check:plans` reprova o recurso que ficar fora da trava.

## Testes

Os testes unitários ficam em `tests/unit.tftest.hcl`. Quando ele passa de umas mil linhas, vira um arquivo por assunto, com o nome do assunto em snake_case, como em `modules/aws/ecs-service/tests`: quem mexe num assunto lê só o arquivo dele. O Terraform não tem como dividir valores entre arquivos, então cada um repete no topo os que usa.

Cada arquivo leva `mock_provider "aws" {}` e `command = plan` em todo `run`. Roda sem credencial, cobre a lógica condicional e cada validação, e confere o comportamento pela interface do módulo. No `plan`, ARN e URL ainda são desconhecidos: para conferi-los, use `override_during = plan`. Um `run` que planeja um exemplo só é simulado se o `versions.tf` do exemplo declara o provider.

O provider simulado planeja tudo como novo. O que o módulo faz com um recurso que já existe se prova em `tests/plans.py`, que `check:plans` planeja com o provider real, sem credencial, a partir de um state escrito à mão. Escreva um caso ali quando o módulo contorna o provider: uma mudança que ele não planeja, planeja errado ou que precisa ser recusada. É o único aviso quando uma versão nova do provider muda esse comportamento. O arquivo prova também uma mudança que o módulo promete fazer sem recriar. Quem responde ao que o provider pergunta à AWS durante o `plan` é a função `answer` do arquivo: com um dicionário ou, para o EC2, com o texto do XML. O exemplo é `modules/aws/dynamodb-table/tests/plans.py`.

O arquivo pode ter também a função `problems`, para um texto que o provider aceita sem olhar e que só a AWS recusaria, como um documento em JSON num argumento. Ela recebe o que cada recurso de um caso aceito vai ter, como `{endereço: atributos}`, e devolve a lista do que está errado. O que o `plan` apaga não chega a ela, nem o atributo que só se conhece no `apply`. Com um `plan` que falhou, ela não é chamada.

O código que um módulo gera ou executa se prova rodando, num caso em `mise-tasks/test/ci`, como o programa que constrói a imagem no `ecs-service`, a função em JavaScript do `cloudfront-distribution` e o modelo VTL dos serviços no `api-gateway-rest`. O arquivo entra na lista `PROVED_BY_TEST_CI` do `ci:changes`, para que mudar só ele rode essa prova.

Um recurso efêmero não pode ser conferido num `assert`. O texto que vai para um argumento write-only passa por um valor local, e o teste confere esse valor.

Um arquivo de teste fora de `tests/`, ou numa pasta dentro dela, é recusado, porque o gate não o executaria. O que só a AWS sabe responder é provado pelos exemplos, no [apply real](#apply-real). Por isso o `complete` usa toda opção que cria um recurso ou que a AWS pode recusar.

Uma opção pode ficar fora do apply real por quatro motivos, e só por eles:

- **Tempo**: estoura o orçamento do [ADR-0001](adr/0001-real-apply-only-in-ci.md).
- **Custo**: exige um recurso caro ou multiplica uma cobrança fixa.
- **Fronteira de segurança**: o papel de teste a nega de propósito, ou ela iniciaria um contêiner, que os testes nunca rodam.
- **Exclusão**: não combina com outra que o `complete` usa, nem cabe no `basic`. Se as variantes não cabem numa chamada só, o `complete` chama o módulo uma segunda vez antes de usar este motivo.

Toda opção nessa condição tem teste unitário, com o motivo num comentário acima dele. O registro fica só ali: nada disso aparece no comentário de abertura, nas descrições de variáveis nem na Wiki. Tudo isso é conferido por revisão.

## Apply real

Num push para uma branch `feature/`, a CI aplica na AWS cada módulo alterado cujo gate passou. Ela aplica os dois exemplos ao mesmo tempo e roda em cada um um segundo `plan`, que não pode propor mudança. Depois, a limpeza apaga tudo direto pela API da AWS, sem `terraform destroy`.

O `acm-certificate` é o único módulo que a CI não aplica: a AWS só emite certificado para um domínio registrado, e os testes não têm um. O gate dele continua obrigatório, e só o mantenedor acrescenta outro módulo a essa exceção ([ADR-0001](adr/0001-real-apply-only-in-ci.md#módulo-que-a-ci-não-aplica)). Os exemplos dele pedem também `zone_name`, o domínio de uma zona que já responde na internet, que a CI não fornece: quem os aplica o informa.

**Um módulo só é aplicado de novo quando muda algo que participa do apply**: o conteúdo do diretório dele, a versão do Terraform ou dos providers, ou o próprio mecanismo, que `mise-tasks/ci/pending` lista. O apply que passa deixa uma prova, o artefato `apply-<módulo>-<hash>` da execução da CI, e as execuções seguintes, de qualquer spec, procuram por ela. O artefato expira em 90 dias. Para repetir um apply sem mudar nada, apague-o na página da execução.

Ela entrega três variáveis pelo ambiente:

| Variável | Valor | Quem a usa |
| --- | --- | --- |
| `AWS_REGION` | a região dos testes | o provider, que a lê sozinho |
| `TF_VAR_name_prefix` | `tfbox-test-<número da execução>-<tentativa>-<sigla>-` | todo exemplo, no nome de todo recurso |
| `TF_VAR_permissions_boundary_arn` | o ARN do permissions boundary | só o exemplo que cria role, com `default = null` |

- **O exemplo declara só as variáveis que usa.** O Terraform ignora as outras. Que o exemplo não fixa região nem zona é cobrado por `check:standard`: a única zona que ele escreve é a que deixa de fora, por ID, no `exclude_zone_ids` do data source ou numa lista `zones_without_<o quê>`, sob um comentário com o motivo. A única região que ele escreve é `us-east-1`, numa `aws_wafv2_web_acl` de escopo `CLOUDFRONT`, que a AWS só guarda lá: o argumento `region` do próprio recurso, nunca um bloco `provider`.
- **A sigla são as iniciais das palavras do nome do diretório do módulo**: `es` para `ecs-service`, `sq` para `sqs-queue`. O nome inteiro não deixaria espaço nos nomes que a AWS limita a 32 caracteres. `check:module-codes` recusa dois módulos com a mesma sigla, porque todos são aplicados ao mesmo tempo. A saída de uma colisão é decisão do mantenedor.
- **O prefixo tem 22 caracteres**, numa execução de número com cinco dígitos, com menos de dez tentativas e com a sigla de duas letras. Sobram 42 num nome de 64, como o da função, o da role e o da regra do EventBridge, e 10 num de 32, como o do load balancer e o do target group. O que o módulo acrescenta ao nome, como `-trigger`, sai dessa sobra.
- **O segundo `plan` é o de uma máquina limpa**: tem o state, mas nada do que o `apply` gravou no diretório do módulo, no do exemplo ou no temporário (`TMPDIR`). Um módulo que constrói um artefato local passa por ele se o `plan` não depende de o artefato existir.

O que o papel de teste permite está em [`aws-test-role.md`](aws-test-role.md#regras-para-exemplos-e-testes).

## Exceções

Uma exceção vale para uma regra e um recurso, fica colada acima dele (sem linha em branco no meio) e traz o motivo:

```hcl
# trivy:ignore:AWS-0096 -- the queue only carries public events
resource "aws_sqs_queue" "this" {
```

```hcl
# tflint-ignore: terraform_unused_declarations # read by the consumer's tooling
```

Curinga, exceção sem motivo (20 caracteres ou mais) e arquivos como `.trivyignore` são recusados por `check:standard`. Se o motivo é bom, é revisão. Enfraquecer um check para o módulo passar nunca é a saída.

## Providers

Os testes rodam com as versões exatas de `tests/providers/versions.tf`, e um provider fora dessa lista não instala. Se um módulo precisa de um novo, acrescente-o ali num commit separado e atualize o lockfile:

```bash
mise exec -- env -u TF_CLI_CONFIG_FILE terraform -chdir=tests/providers providers lock -platform=linux_amd64
```

O `tls` está na lista só para os exemplos, que geram com ele um certificado autoassinado na própria execução, sem domínio. Nenhum módulo o usa.

O `random` existe para sortear valores efêmeros. Nenhum módulo usa os recursos dele, que guardam o valor no state.
