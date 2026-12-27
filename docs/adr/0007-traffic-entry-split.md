# Entrada de tráfego dividida entre o load balancer e o serviço

## Contexto

Um serviço ECS atrás de um load balancer exige várias peças além dos dois: security groups com regras dos dois lados, listeners, um target group e, num Application Load Balancer, uma regra que leva até ele. Cada peça precisa de um único dono, para que uma declaração não dispute um recurso com a outra.

Algumas são de todos os serviços, e outras existem uma por serviço. Num Application, os serviços dividem os mesmos listeners. Num Network Load Balancer, cada porta atende um único serviço.

## Decisão

O que é compartilhado fica no `load-balancer`, e o que existe um por serviço fica no `ecs-service`:

- **`load-balancer`**: o load balancer, o security group dele e, no Application, os listeners.
- **`ecs-service`**: o target group e o que leva o tráfego até ele, que é uma regra no Application e o próprio listener no Network.

**O serviço escreve as regras de security group dos dois lados**: a entrada no grupo dele e a saída no grupo do load balancer.

**Os módulos nunca se chamam e só trocam strings**, como o ARN de um listener e o ID de um security group. Quem os liga é quem os declara. Por isso o load balancer pode viver em outro state, ou nem ter sido criado pelo módulo.

**Um só módulo atende os dois tipos de load balancer**, escolhido em `type`.

A divisão segue a dos produtos da própria AWS. No ECS Express Mode, load balancer, listener e security group são compartilhados, e cada serviço tem target group, regra e certificado.

## Alternativas recusadas

- **Dois módulos, um por tipo.** O recurso principal é o mesmo e, com os listeners do Network no serviço, os tipos diferem pouco dentro do módulo. Com um só, quem precisa de um load balancer não escolhe entre módulos.
- **O `load-balancer` criando os target groups.** Cada serviço novo mexeria no bloco do load balancer, e a AWS só aceita um load balancer por target group.
- **O `ecs-service` criando o próprio certificado.** Ele repetiria a escolha da zona, a espera pela emissão e o contorno do registro de validação do `acm-certificate`, e dois serviços no mesmo domínio dividiriam um registro só. O certificado sai de uma chamada do `acm-certificate`, e o serviço recebe o ARN em `load_balancer.rule.certificate`. Reabre com várias aplicações, cada uma com domínio próprio fora do curinga.

## Consequências

- Pôr um serviço novo atrás de um load balancer que já existe mexe só no bloco do serviço.
- Quem aplica o serviço precisa de permissão no Elastic Load Balancing e no security group do load balancer.
- O `load-balancer` tem opções que só valem para um tipo, e cada uma pede uma validação que a recuse no outro. Os dois tipos também dividem a mesma linha de versões.
- Os exemplos de cada módulo criam as peças do vizinho como recursos crus. O apply real não prova os dois módulos juntos.
- Reabra esta decisão, para dividir o `load-balancer`, quando as opções exclusivas de um tipo dominarem a interface ou quando entrar um terceiro tipo.
