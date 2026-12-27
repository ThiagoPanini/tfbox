# Conta principal com papel confinado, em vez de conta separada

## Contexto

O apply real cria e destrói recursos de verdade, e os que não são de teste precisam ficar fora do alcance da CI. Há dois caminhos: uma conta AWS só para os testes, ou a conta principal com o papel da CI confinado.

## Decisão

Os testes usam a conta principal, e o confinamento está na política do papel de teste:

- ele só age sobre recursos com o prefixo `tfbox-test-`, no nome ou na tag `Name`, nos serviços que os módulos cobrem;
- ele só cria roles que levam um permissions boundary, para não conseguir criar uma mais poderosa que ele, com as exceções registradas em ["Reaberturas"](#reaberturas);
- ele só age na região `ca-central-1`, reservada aos testes: nada além deles é criado nela. As listagens da AWS e o barramento padrão do EventBridge não aceitam restrição por prefixo, e a região reservada limita o que o papel enxerga.

## Consequências

- O isolamento vale o que a política vale. O que o IAM não fecha está em ["Limites conhecidos"](../aws-test-role.md#limites-conhecidos).
- A limpeza falha se restar na região uma função Lambda sem o prefixo `tfbox-test-`: é o sinal de que a região deixou de ser só dos testes.
- Mudança em `infra/test-role/` é mudança na fronteira de segurança do projeto, e só chega à conta com uma sessão aberta pelo mantenedor ([ADR-0001](0001-real-apply-only-in-ci.md)).
- Reabra esta decisão quando um módulo exigir um serviço que o papel ainda não cobre, ou se houver dados de terceiros na conta.

## Reaberturas

- **2026-12-24, por causa do ECS: mantida.** Clusters não executam código e aceitam confinamento por prefixo. O papel também pode criar a service-linked role do ECS, a única role sem o permissions boundary: a AWS fixa as permissões dela, e só o ECS a assume. Um módulo que execute contêiner exige reabrir de novo.
- **2026-12-25, por causa do `ecs-service`: mantida, com a garantia mudando de natureza.** Antes, o IAM impedia o papel de executar contêiner. Agora ele cria serviços, e o IAM não limita quantas tarefas um serviço pede. O que garante que nenhum contêiner de teste rode é que os exemplos pedem zero tarefas e que uma tarefa não teria rota para a internet, de onde vem a imagem: o papel nega serviço com IP público e não cria rota, gateway, NAT nem endpoint. Rodar task avulsa e abrir sessão em contêiner continuam negados. Security groups e alvos de escala não têm nome no ARN, e passam a ser confinados pela tag `Name`. O papel também pode criar a service-linked role do Application Auto Scaling para o ECS, a segunda sem o permissions boundary, pela mesma razão da primeira. Um módulo que precise de uma tarefa rodando exige reabrir de novo.
- **2026-12-25, por causa do `load-balancer`: mantida.** Load balancers, target groups, buckets e certificados de servidor do IAM levam o nome no ARN, e listeners e regras levam o do load balancer: tudo é confinado pelo prefixo. O papel nega criar load balancer com endereço público e ler o conteúdo de um objeto. O ACM ficou de fora, porque o ARN de um certificado de lá é um identificador aleatório. A service-linked role do Elastic Load Balancing também: ela é criada uma vez, [fora do papel](../aws-test-role.md#service-linked-role-do-elastic-load-balancing).
- **2026-12-27, por causa do `route53-zone`: mantida, com duas frases da decisão deixando de valer por inteiro, a do prefixo e a da região única.** Uma zona do Route 53 tem só um identificador no ARN e não aceita condição por tag. O papel só muda registro cujo nome casa com `*tfbox-test-*.test`, domínio reservado a testes, mas no resto alcança zonas com ou sem o prefixo: cria uma com qualquer nome, lê os registros e as tags, escreve tags, liga e desliga o log de consultas e apaga a que só tem NS e SOA. Também troca políticas de log da conta. A região deixa de ser uma só porque o Route 53 é global, o IAM o avalia como `us-east-1` e o log de consultas dele só existe nela. Os logs continuam negados fora de `ca-central-1` e `us-east-1`, e `us-east-1` não é reservada aos testes. O que fica alcançável está em ["Limites conhecidos"](../aws-test-role.md#zonas-do-route-53).
