# A chave de cliente nasce numa pilha do CloudFormation

## Contexto

Numa REST API, cada cliente tem uma chave, ligada a um plano de uso com limite e cota. O recurso do provider grava o valor da chave no state ([#26739](https://github.com/hashicorp/terraform-provider-aws/issues/26739)), e a regra 5 do [padrão](../module-standard.md) proíbe. O Cloud Control também devolve o valor. Uma pilha do CloudFormation devolve só o ID.

## Decisão

**Cada cliente tem uma pilha, com a chave e o ID dela como único output.** O vínculo com o plano é um recurso do Cloud Control, fora da pilha, substituído quando muda o plano ou a chave. O Terraform não lê nem grava o valor: quem entrega a chave ao cliente a lê com a AWS CLI.

**Quem já tem uma chave a informa pelo ID**: a de outra API, para o cliente ter uma só, ou uma com valor escolhido fora.

## Alternativas recusadas

- **A chave no state, com exceção à regra 5.** Segurança.
- **Clientes cadastrados à mão.** A lista de clientes deixa de estar no código.
- **Uma pilha para todos os clientes.** Cada cliente novo deixaria os outros com o ID desconhecido no `plan`.
- **O vínculo dentro da pilha.** A AWS aceita uma chave em um plano só por API, e o CloudFormation criaria o vínculo novo antes de apagar o velho.

## Consequências

- Quem aplica precisa de permissão no CloudFormation e no Cloud Control.
- Cada cliente é uma pilha a mais no console.
- O valor da chave não se escolhe, a não ser criando-a fora.
- Um cliente que muda de plano recebe 403 por alguns segundos, com a mesma chave.
- A chave leva o nome da API e do cliente, então renomear um dos dois troca a chave.
- Reabra se o provider passar a criar a chave sem guardar o valor no state.
