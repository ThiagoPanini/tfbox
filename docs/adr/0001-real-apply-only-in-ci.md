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
- Um módulo só é aplicado de novo quando muda o conteúdo dele, a versão do Terraform ou dos providers, ou o próprio mecanismo. A prova do apply só vale se veio de uma branch `feature/` deste repositório, de uma execução que deixou a conta limpa. Sem ela, o módulo é aplicado outra vez.

Em três medições, em 2026-12-24, o estágio levou de 2min16s a 3min06s com os seis módulos em paralelo. O mais lento é sempre o job da fila, e a variação vem do SQS, que às vezes demora a mostrar uma mudança já aceita. Os seis só são reaplicados juntos quando muda o mecanismo ou a versão de uma ferramenta: num push que alterou um só módulo, o estágio levou 1min31s.

Critério de abandono: o apply real sai da CI se o estágio passar de 3 minutos num push que altera um só módulo. O outro critério era não ter achado nenhum defeito com os seis módulos prontos, e ele achou um: na região de teste, a AWS recusou a política de proteção de dados do tópico SNS, que passava em todos os checks locais.

O limite sobe para 6 minutos num push que altera só o `load-balancer`, e para 10 num que altera o `ecs-service`. Os exemplos dos dois criam load balancers, e a AWS leva de 2min11s a 2min54s para criar um.

Num que altera só o `api-gateway`, ele também é de 6 minutos: o exemplo `complete` cria uma ponte para a rede privada (VPC link) e um load balancer, e a AWS leva minutos para criar cada um. A estimativa do estágio, feita antes do primeiro apply, é de 4 minutos, com as duas criações em paralelo.

Num que altera só o `route53-zone`, ele é de 4 minutos. O provider espera pelo menos 15 segundos a cada escrita no Route 53, e a estimativa, feita antes do primeiro apply, vai de 175 a 205 segundos.

Num que altera só o `vpc`, ele é de 8 minutos. O exemplo `complete` cria um NAT, que leva cerca de 1min46s para ficar pronto, e endpoints de interface, cerca de 30 segundos, e a limpeza espera o NAT sair para soltar o endereço dele. A estimativa do estágio, feita antes do primeiro apply, era de 6 minutos, e de 7 no pior caso. Em 2026-12-27, o primeiro apply criou o NAT em 2min5s, o job do módulo levou 2min44s, e o estágio, junto com o `lambda-function`, 6min13s, dos quais 2min57s na limpeza. Cada apply custa cerca de US$ 0,20.

Num que altera só o `lambda-function`, ele passa a ser de 5 minutos: o exemplo `complete` põe a função na VPC, e a AWS leva alguns minutos para criar as interfaces de rede dela. Em 2026-12-27, o primeiro apply nessa forma criou a função na rede em 2min27s, e o job do módulo levou 3min4s. O limite não baixa, porque o estágio soma a isso a limpeza.

O `ecs-service` precisa de mais por causa da limpeza: o exemplo dele tem um listener TLS num Network Load Balancer, e a AWS segura o certificado por cerca de 3min30s depois de o load balancer ser apagado. Em 2026-12-26, com os nove módulos em paralelo, o estágio levou 8min17s. A alternativa era tirar esse listener do apply real, o que perderia a prova e deixaria o estágio em cerca de 6 minutos, ainda no limite.

Num que altera só o `cloudfront-distribution`, ele é de 10 minutos. Os exemplos usam `wait_for_deployment = false`, e o apply leva perto de 2 minutos; o resto é da limpeza, que desliga cada distribuição e só a apaga depois de a AWS publicar a mudança, o que leva minutos. A estimativa, feita antes do primeiro apply, vai de 5 a 9 minutos. Por isso a limpeza insiste por até 20 minutos no que sobra, num job de 25, e o job desse módulo vai a 30, e não a 10: a primeira origem em VPC de um load balancer leva até 15 minutos para nascer.

A ligação privada, a origem `load_balancer`, entra no apply real uma única vez, com um Application Load Balancer interno no `examples/complete`, num commit que outro reverte em seguida. Com ela, o estágio passaria de 20 minutos em toda mudança, e é o motivo Tempo do [padrão de módulo](../module-standard.md#testes). Como o teto de 30 minutos é escolhido pelo nome do módulo, essa prova não mexe no `apply.yml`.

Num que altera só o `rds-instance`, ele é de 20 minutos, porque um banco demora a nascer e a limpeza só termina depois de ele sair. A estimativa do estágio, feita antes do primeiro apply, era de 13 minutos, e de 17 num dia ruim. Em 2026-12-28, o primeiro apply verde levou 18min20s: o PostgreSQL do `basic` nasceu em 598 s e o MySQL do `complete`, em 813 s, o job do módulo levou 879 s e a limpeza, 205 s, dos quais 97 s até a AWS soltar o que os bancos seguravam. Com o Enhanced Monitoring ligado, o MySQL tinha levado 18min16s. O job desse módulo vai a 20, e não a 10. Como toda mudança no mecanismo reaplica todos os módulos, um push dela passa a levar cerca de 18 minutos na AWS. Cada apply custa centavos de dólar.

Num que altera só o `rds-aurora`, ele é de 35 minutos, porque um nó do Aurora demora a nascer e ainda mais a sair, e a limpeza só termina depois de o cluster sumir, com os nós. Em logs públicos do Terraform, a mediana para um nó nascer vai de 6 a 7 minutos, um de classe fixa já levou 20min42s, e apagar um sem servidor leva perto de 12 minutos. `ca-central-1` é mais lenta que isso. Nos dois primeiros applies, o job do módulo levou 18 e 19 minutos, a limpeza, perto de 7, e o estágio, 25. Um nó levou de 8 a 17 minutos para nascer, sem servidor ou de classe fixa. O job desse módulo vai a 30, e a limpeza fica como está, num job de 25 em que insiste por até 20 minutos. Um push que muda o mecanismo passa de cerca de 18 minutos na AWS para até 35. Cada apply custa cerca de US$ 0,50.

Num que altera só o `api-gateway-rest`, ele é de 10 minutos. O exemplo `complete` cria três REST APIs, um load balancer, uma ponte para ele, um domínio público e um privado, e a limpeza apaga uma REST API a cada 30 segundos, como a AWS deixa: cerca de 90 segundos só nisso, com a do `basic`. A estimativa do estágio, feita antes do primeiro apply, é de 6 a 7 minutos. Nos testes do provider, o load balancer interno levou de 2min11s a 2min54s para nascer, a ponte, cerca de 2min5s, o domínio público, de 75 a 133 segundos, o privado, 16 segundos, e a associação dele, de 158 a 352, e o certificado só sai cerca de 3min30s depois do load balancer. O job desse módulo vai a 20, e não a 10: a AWS fala em cerca de 15 minutos para um domínio privado nascer. Em 2026-12-28, o primeiro apply inteiro levou 7min21s no job do módulo, com a prova única. Em 2026-12-29, num push que só reaplicava este módulo, o job levou 3min14s, a limpeza, 19min52s, e o estágio, 23min33s. Ele passa dos 10 minutos porque o ACM ainda segura o certificado dos domínios depois de eles saírem, por 986 a 1.007 segundos, medidos em três execuções. Nada do exemplo é cortado, e a limpeza passa a insistir por até 25 minutos, num job de 30.

A prova única do `api-gateway-rest` entrou no `examples/complete` num commit que outro reverteu: uma função fez 25 requisições de verdade à API, de token, claims, fila com texto hostil, chave de cliente, cache, streaming e CORS, e as 25 passaram, em 30 segundos. Um cabeçalho é achado sem diferenciar maiúsculas, e ninguém recebeu do cache a resposta de outra pessoa.

O estágio vai da escolha dos módulos, o job `pending`, ao fim da limpeza. `mise run ci:watch` mostra o tempo dele e o limite que vale para os módulos aplicados.

## Módulo que a CI não aplica

O `acm-certificate` é publicado sem apply real, e é o único. A AWS só emite certificado para um domínio registrado, e o mantenedor decidiu, em 2026-12-26, não comprar um para os testes. É o motivo de custo do [padrão de módulo](../module-standard.md#testes), que aqui vale para o módulo inteiro, e não para uma opção.

A lista dos módulos que a CI nunca aplica fica em `mise-tasks/ci/pending`, cada um com o motivo, e **só o mantenedor acrescenta outro**. O gate do módulo continua obrigatório, o log da execução diz que ele não foi aplicado e por quê, e, para o resto da CI, ele fica como um módulo já provado.

A exceção reabre quando houver um domínio de teste.

## Consequências

- Que o `terraform destroy` funciona não é provado: um módulo que a AWS cria e o Terraform não consegue destruir passa.
- Se uma execução deixa sobras e a seguinte volta os módulos a um conteúdo já provado, nada é aplicado, e as sobras ficam na conta até o próximo apply ou a [limpeza à mão](../aws-test-role.md#limpar-sobras).
- O que só a AWS recusa aparece depois do push. Na máquina, o retorno vem do gate, que dispensa credencial.
- No `acm-certificate`, o que só a AWS recusa aparece no primeiro uso real.
- Uma permissão que falte ao papel custa um login do mantenedor: o agente corrige o template e o reaplica ([`docs/aws-test-role.md`](../aws-test-role.md)).
- Enquanto a sessão está aberta, o agente pode o que o usuário do mantenedor pode. O que limita isso é a regra do `AGENTS.md`, e não o IAM.
- Só as branches `feature/` podem assumir o papel. As atualizações do Renovate passam pelo gate, sem apply real: uma quebra de apply causada por elas aparece na execução seguinte de uma branch de trabalho.
