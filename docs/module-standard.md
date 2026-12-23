# Padrão de módulo

Todo módulo sob `aws/` segue estas dez regras. O módulo está pronto quando o gate fica verde nas duas versões do Terraform e as partes marcadas como **revisão** foram conferidas:

```bash
mise run check aws/<módulo>                  # Terraform atual
MISE_ENV=tfmin mise run check aws/<módulo>   # Terraform mínimo
```

Cada regra termina com quem a cobra. `tests/gate/module` é um módulo mínimo que passa em todos os checks.

## Regras

1. **Estrutura.** Cada módulo vive em `aws/<módulo>/`, sem README:

   ```text
   main.tf  variables.tf  outputs.tf  versions.tf
   examples/basic/     main.tf  variables.tf  outputs.tf  versions.tf
   examples/complete/  main.tf  variables.tf  outputs.tf  versions.tf
   tests/unit.tftest.hcl
   tests/integration.tftest.hcl
   ```

   Outros arquivos `.tf` agrupam recursos por assunto, como no guia de estilo da HashiCorp. Os exemplos são só esses dois, aplicáveis sem edição, e todo nome de recurso neles começa com a variável `name_prefix`. Os testes estão descritos [abaixo](#testes).
   Cobrado por `check:standard`, `check:lint` e `check:example`.

2. **Documentação no código.** O `main.tf` abre com um único comentário `/** ... */`, que diz o que o módulo cria, as decisões de desenho e as ressalvas. Ele vira a introdução do módulo na Wiki, no meio da página, então não começa com título (`# ...`). Fora dele só há comentários `#`, e nenhum arquivo tem cabeçalho.
   Cobrado por `check:standard`; o conteúdo, por revisão.

3. **Um recurso principal.** O módulo leva o nome do recurso principal e cria tudo o que é preciso para entregá-lo. Composição de vários recursos principais não pertence a este repositório.
   Cobrado por revisão.

4. **Uma instância por chamada.** Quem quer várias usa `for_each` no bloco `module`. O módulo não recebe lista de instâncias nem configura provider, o que impediria o `for_each`.
   O bloco `provider` é cobrado por `check:standard`; o resto, por revisão.

5. **Seguro por padrão.** Criptografia ligada, retenção finita, acesso mínimo. Quem precisa do contrário desliga de forma explícita, por uma variável.
   Severidade alta ou crítica é cobrada por `check:security`, no módulo e com os valores de cada exemplo; o resto, por revisão. Exceções seguem a [forma abaixo](#exceções).

6. **Sub-recurso opcional é um objeto.** Uma única variável do tipo `object`, que vale `null` quando o sub-recurso está desligado. Não há booleano `create_*` com uma família de variáveis prefixadas.
   Cobrado por revisão.

7. **Nada é gravado no disco de quem chama.** O módulo pode ler arquivos de quem o chama. Shell só é permitido quando construir um artefato é o propósito do módulo, o que hoje vale só para `aws/lambda-layer`: nesse caso usa-se `terraform_data`, o comentário de abertura documenta o que a máquina precisa ter e o teste de integração prova a idempotência.
   O shell é cobrado por `check:standard`. Os providers que gravam arquivos ou executam comandos (`local`, `null`, `external`) não estão disponíveis, o que é cobrado por `check:unit`. O resto, por revisão.

8. **Nome e tags passam sem transformação.** A convenção de nomes é de quem consome. Só se acrescenta o sufixo que a AWS exige, como `.fifo`. Todo nome que o módulo deriva começa com o nome do recurso principal (`<nome>-trigger`, nunca `trigger-<nome>`), e o teste unitário confere isso com `startswith`: o [papel de teste](aws-test-role.md#regras-para-exemplos-e-testes) nega o que foge do prefixo.
   Cobrado por revisão.

9. **Interface descrita e testada.** Toda variável e todo output têm descrição, e toda variável tem tipo. Cada bloco `validation` tem um `run` próprio que espera a falha dele (`expect_failures`).
   Cobrado por `check:lint` e `check:standard`. Que a falha esperada é a daquela validação, por revisão.

10. **Versões sem teto.** `required_version = ">= 1.15"` e provider AWS `">= 6.0"`, ou um piso maior dentro da 6 se o módulo usa algo que a 6.0 não tem. Outros providers também só declaram piso. Tudo fica no `versions.tf`.
    Cobrado por `check:standard`, `check:lint` e `check:unit`.

Declaração sem uso, provider usado e não declarado e formatação fora do padrão também barram o módulo (`check:lint` e `check:format`).

## Testes

- **Unitários** (`tests/unit.tftest.hcl`): `mock_provider "aws" {}` e `command = plan` em todo `run`. Rodam sem credencial, cobrem a lógica condicional e cada validação, e conferem o comportamento pela interface do módulo. No `plan`, ARN e URL ainda são desconhecidos: para conferi-los, use `override_during = plan`.
- **Integração** (`tests/integration.tftest.hcl`): aplica os exemplos com `command = apply` e confere atributos e outputs, sem simular nada. Só a CI o executa. O arquivo não define `name_prefix`: o valor dele venceria, em silêncio, o que a CI entrega por `TF_VAR_name_prefix`.

Nenhum outro arquivo `.tftest.hcl` é aceito, porque o gate não o executaria.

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
