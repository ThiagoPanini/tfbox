# Apply real somente na CI

## Contexto

Teste com provider simulado não revela o que só a API da AWS recusa, então um módulo precisa de apply real antes do merge. Quem implementa é um agente de IA na máquina do mantenedor: uma credencial permanente ali daria a ele como agir na conta a qualquer momento, sem que o mantenedor soubesse.

O apply real também custa tempo de entrega. O primeiro da fila SQS levou 9min26s, dos quais 68% foram `terraform destroy`: o provider confere cada fila apagada por pelo menos 45 segundos, e isso não se configura.

## Decisão

O apply real acontece somente na CI, com o papel de teste assumido por OIDC. Não há chave de longa duração em lugar nenhum.

Da máquina, o agente só opera a conta para reaplicar o papel de teste ou a pedido do mantenedor, com uma sessão temporária que o mantenedor abre (`aws login`) e que expira em até 12 horas.

O apply é o mais enxuto que ainda responde se a AWS aceita o módulo:

- Cada exemplo é aplicado uma vez, e um segundo `plan`, feito como em outra máquina, precisa sair vazio.
- Não há `terraform destroy`. A limpeza apaga os recursos direto pela API.
- Um módulo só é aplicado de novo quando muda o conteúdo dele, a versão do Terraform ou dos providers, ou o próprio mecanismo. A prova do apply só vale se veio da branch de trabalho deste repositório, de uma execução que deixou a conta limpa. Sem ela, o módulo é aplicado outra vez.

Em três medições, em 2026-12-24, o estágio levou de 2min16s a 3min06s com os seis módulos em paralelo. O mais lento é sempre o job da fila, e a variação vem do SQS, que às vezes demora a mostrar uma mudança já aceita. Os seis só são reaplicados juntos quando muda o mecanismo ou a versão de uma ferramenta: num push que alterou um só módulo, o estágio levou 1min31s.

Critério de abandono: o apply real sai da CI se o estágio passar de 3 minutos num push que altera um só módulo. O outro critério era não ter achado nenhum defeito com os seis módulos prontos, e ele achou um: na região de teste, a AWS recusou a política de proteção de dados do tópico SNS, que passava em todos os checks locais.

O limite sobe para 6 minutos num push que altera só o `load-balancer` ou só o `ecs-service`. Os exemplos dos dois criam load balancers, e a AWS leva de 2min19s a 2min54s para criar um, segundo nove logs públicos.

## Consequências

- Que o `terraform destroy` funciona não é provado: um módulo que a AWS cria e o Terraform não consegue destruir passa.
- Se uma execução deixa sobras e a seguinte volta os módulos a um conteúdo já provado, nada é aplicado, e as sobras ficam na conta até o próximo apply ou a [limpeza à mão](../aws-test-role.md#limpar-sobras).
- O que só a AWS recusa aparece depois do push. Na máquina, o retorno vem do gate, que dispensa credencial.
- Uma permissão que falte ao papel custa um login do mantenedor: o agente corrige o template e o reaplica ([`docs/aws-test-role.md`](../aws-test-role.md)).
- Enquanto a sessão está aberta, o agente pode o que o usuário do mantenedor pode. O que limita isso é a regra do `AGENTS.md`, e não o IAM.
- Só a branch de trabalho pode assumir o papel. As atualizações do Renovate passam pelo gate, sem apply real: uma quebra de apply causada por elas aparece na execução seguinte da branch de trabalho.
