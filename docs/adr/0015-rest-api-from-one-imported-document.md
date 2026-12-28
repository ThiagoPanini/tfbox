# Uma REST API por um documento só, importado à parte

## Contexto

Numa REST API, cada caminho, método, integração e resposta é um recurso do provider, e nada vai ao ar sem um deployment novo, que o Terraform não sabe quando criar. Cinco rotas com CORS dão 34 recursos, a rota removida segue publicada e a integração substituída é apagada logo depois de criada ([#21907](https://github.com/hashicorp/terraform-provider-aws/issues/21907)). A AWS também aceita a API inteira num documento OpenAPI, que o provider manda pelo argumento `body` da API ou por um recurso à parte.

## Decisão

**As rotas, os destinos, os autorizadores e o resto da API vão num documento OpenAPI só**, que o módulo gera das rotas ou completa a partir do contrato de quem chama. A API nasce sem documento, o `aws_api_gateway_rest_api_put` o importa, e o deployment é trocado quando o que foi importado muda. O deployment e o estágio levam `create_before_destroy`, que alcança tudo de que o estágio depende: o que sai só é apagado depois de a API nova estar no ar.

**O recurso da API e os outputs `url`, `host`, `id` e `execution_arn` não leem `integrations`, `routes`, `contract`, `authorizers`, `usage_plans`, `policy` nem `web_acl`.** É o que deixa uma função receber a URL da própria API sem fechar um ciclo.

**A função entra no documento por uma variável de estágio**, e não pelo ARN, para uma função nova não transformar o documento inteiro em valor desconhecido no `plan`. A de outra conta vai pelo ARN, porque a AWS não a aceita na variável.

## Alternativas recusadas

- **Um recurso por rota.** São dezenas de recursos, e os dois erros do contexto.
- **O argumento `body` da API.** Fecha ciclo: para o Terraform uma variável é um nó só, e ler o tempo limite de um destino já faz a API depender da função inteira, que espera a URL da API.

## Consequências

- Toda mudança de rota aparece no `plan` como uma importação e uma publicação substituídas, e não como a rota.
- Uma mudança feita no console não aparece no `plan`.
- A importação sempre sobrescreve, e o que falta no documento volta ao padrão da AWS. Ele leva tudo o que é da API, até o nome e a política.
- Uma função recriada com o mesmo nome falha com «already exists», porque a permissão nova é criada antes da velha sair. O remédio é mudar o nome.
- Reabra se o provider passar a importar sem sobrescrever ([#42497](https://github.com/hashicorp/terraform-provider-aws/issues/42497)) ou se passar a comparar o que está na AWS com o documento. O autorizador `jwt` também vai pelo documento porque o recurso do provider ainda não o tem ([#51086](https://github.com/hashicorp/terraform-provider-aws/issues/51086)).
