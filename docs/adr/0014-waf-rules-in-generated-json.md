# As regras do WAF num JSON gerado pelo módulo

## Contexto

Uma web ACL é uma lista de regras, e cada regra é uma árvore de condições. No provider, há três formas de a escrever, e as três doem:

- **No recurso da web ACL**, cada nível é um bloco. São três níveis de aninhamento, mudar uma regra mostra todas saindo e entrando no `plan` ([#25669](https://github.com/hashicorp/terraform-provider-aws/issues/25669)), e algumas mudam em todo `plan` ([#33124](https://github.com/hashicorp/terraform-provider-aws/issues/33124)).
- **Um recurso por regra**, que o provider recomenda.
- **Um texto só**, `rule_json`, na forma da API da AWS. O provider confere só a sintaxe dele.

## Decisão

**O `waf-web-acl` gera a lista inteira num JSON só**, o `rule_json`, com uma prioridade fixa para cada tipo de regra. Quem chama fala em grupos, limites, exceções e condições, e não na forma do provider.

## Alternativas recusadas

- **As regras no próprio recurso.** O `plan` não se lê, e há diferença eterna.
- **O recurso por regra.** Aplicar uma regra apaga a proteção dos dados do log ([#49388](https://github.com/hashicorp/terraform-provider-aws/issues/49388)), e o `plan` fica lento ([#47875](https://github.com/hashicorp/terraform-provider-aws/issues/47875)).
- **Repassar a forma do provider a quem chama**, como os módulos públicos. São milhares de linhas, e o erro continua com quem escreve.

## Consequências

- O `plan` mostra o que mudou em cada regra, e não a lista inteira saindo e entrando. Uma regra inserida no meio de `rules`, ou um limite que vem antes de outro na ordem das chaves, muda também a prioridade dos seguintes. A primeira condição `ips` de uma regra deixa todas desconhecidas naquele `plan`.
- Uma mudança feita no console não aparece no `plan`, porque o provider relê o JSON do state, e a próxima mudança do Terraform passa por cima dela ([#43166](https://github.com/hashicorp/terraform-provider-aws/issues/43166)).
- Uma chave errada no JSON é silenciosa: o provider a descarta, e o segundo `plan` da CI sai vazio. Por isso o `tests/plans.py` do módulo confere o que o `plan` vai criar contra o modelo da API que vem na AWS CLI.
- Quem quer o que as listas não cobrem escreve o JSON da AWS, em `statement` ou em `config`.
- Reabra esta decisão quando o provider passar a comparar o JSON com a AWS e a diferença eterna sumir.
