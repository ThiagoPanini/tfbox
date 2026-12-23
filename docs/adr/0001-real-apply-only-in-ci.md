# Apply real somente na CI

## Contexto

Teste com provider simulado não revela o que só a API da AWS recusa, então um módulo precisa de apply real antes do merge. Quem implementa é um agente de IA na máquina do mantenedor: uma credencial da AWS ali, ou uma chave de longa duração guardada em qualquer lugar, daria a ele como agir na conta.

## Decisão

O apply real acontece somente na CI, com o papel de teste assumido por OIDC. Não há credencial da AWS na máquina nem chave de longa duração.

## Consequências

- O que só a AWS recusa aparece depois do push. Na máquina, o retorno vem do gate, que dispensa credencial.
- Uma permissão que falte ao papel custa um passo humano: o agente corrige o template e o mantenedor o reaplica ([`docs/aws-test-role.md`](../aws-test-role.md)).
- Só a branch de trabalho pode assumir o papel. As atualizações do Renovate passam pelo gate, sem apply real: uma quebra de apply causada por elas aparece na execução seguinte da branch de trabalho.
