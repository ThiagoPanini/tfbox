# Apply real somente na CI

## Contexto

Teste com provider simulado não revela o que só a API da AWS recusa, então um módulo precisa de apply real antes do merge. Quem implementa é um agente de IA na máquina do mantenedor: uma credencial permanente ali daria a ele como agir na conta a qualquer momento, sem que o mantenedor soubesse.

## Decisão

O apply real acontece somente na CI, com o papel de teste assumido por OIDC. Não há chave de longa duração em lugar nenhum.

Da máquina, o agente só opera a conta para reaplicar o papel de teste ou a pedido do mantenedor, com uma sessão temporária que o mantenedor abre (`aws login`) e que expira em até 12 horas.

## Consequências

- O que só a AWS recusa aparece depois do push. Na máquina, o retorno vem do gate, que dispensa credencial.
- Uma permissão que falte ao papel custa um login do mantenedor: o agente corrige o template e o reaplica ([`docs/aws-test-role.md`](../aws-test-role.md)).
- Enquanto a sessão está aberta, o agente pode o que o usuário do mantenedor pode. O que limita isso é a regra do `AGENTS.md`, e não o IAM.
- Só a branch de trabalho pode assumir o papel. As atualizações do Renovate passam pelo gate, sem apply real: uma quebra de apply causada por elas aparece na execução seguinte da branch de trabalho.
