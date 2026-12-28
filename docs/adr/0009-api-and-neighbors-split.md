# Divisão entre a API e os vizinhos

## Contexto

A API é a porta de entrada dos outros módulos. Ela recebe o ARN de uma função, de um listener ou de um serviço, e quase sempre um vizinho recebe algo dela de volta, como a URL ou o security group da ponte para a rede privada (VPC link). A ligação ainda pede peças que não são de um lado só: a permissão para chamar a função, as regras de rede, o domínio e a lista de endereços dos serviços. Cada peça precisa de um único dono, como no [ADR-0007](0007-traffic-entry-split.md). E a AWS tem dois tipos de API para o mesmo trabalho, HTTP e REST, cada um com a sua família de recursos.

## Decisão

**Há um módulo por tipo de API**: `api-gateway` para a HTTP e `api-gateway-rest` para a REST. No que é comum, os dois são chamados da mesma forma (`integrations`, `routes`, `contract`, `authorizers`, `throttling`, `access_logs`, `domain` e os outputs): para quem não usa nada exclusivo, trocar de tipo é trocar o `source`.

**A HTTP é o padrão, e a REST é para o que só ela faz**: chave e cota por cliente, WAF, validação do corpo, cache, acesso só pela rede privada e respostas longas. O `api-gateway-rest` recusa no `plan`, com a alternativa escrita, o que a REST não faz, como o Cloud Map de destino, o evento 2.0 numa função, a ação do AppConfig e a reescrita da resposta de um proxy. A forma da REST está no [ADR-0015](0015-rest-api-from-one-imported-document.md), e a chave dos clientes, no [ADR-0016](0016-client-key-from-a-cloudformation-stack.md).

**A API escreve a permissão da função**, a de cada destino Lambda e a de cada função autorizadora. Quando a função é de outra conta, quem chama desliga a permissão e escreve a dele, com o output `execution_arn`.

**Com ponte própria, a API escreve as regras de rede dos dois lados**, entre ela e o load balancer: a saída no security group da ponte e a entrada no do load balancer, quando quem chama informa esse grupo. O `load-balancer` é chamado então com `ingress_rules = {}`. Numa ponte que já existe, a API não escreve nenhuma regra, porque uma segunda API repetiria a mesma regra, e a AWS a recusa. Num serviço ECS sem load balancer, quem escreve os dois lados é o `ecs-service`, como o ADR-0007 já faz.

**A função autorizadora fica fora do módulo.** O código dela é próprio de cada caso, e o caso genérico já é o `jwt`. O módulo recebe a função pronta, e o comentário de abertura mostra a função e a API na mesma configuração.

**O módulo cria o domínio ou usa um que já existe.** Com um certificado, ele cria o domínio. Sem um, liga a API a um caminho de um domínio criado por outra API ou por outro projeto. O certificado e o registro DNS são de outros módulos.

**O `ecs-cluster` cria o namespace, e o `ecs-service` se registra em qualquer um**, criado pelo cluster ou não. O namespace do Cloud Map, que é a lista de endereços, vale para todos os serviços. O registro existe um por serviço, e é o ARN dele que a API recebe como destino.

Como no ADR-0007, os módulos nunca se chamam e só trocam strings.

## Alternativas recusadas

- **Um só módulo para HTTP e REST**, escolhido em `type`, como no `load-balancer`. Lá os dois tipos são o mesmo recurso. Aqui as famílias são diferentes, e quase nada do código serviria aos dois.
- **Quem chama escrever a permissão e as regras de rede.** O que falta ali não aparece no `plan` nem no `apply`, só na requisição: sem a permissão, a API responde 500.
- **Um módulo próprio para o domínio.** O domínio nasce numa API, e as outras o usam.
- **O `ecs-service` criar o namespace.** Ele é um para vários serviços, e cada um disputaria o recurso com os outros.

## Consequências

- Para nenhuma ligação fechar um ciclo, o recurso da API e o output `url` não leem `integrations`, `routes`, `contract` nem `authorizers`, e o security group da ponte não lê `integrations`, nem direto nem por um `local`, uma `validation` ou uma `precondition`.
- Sem o security group do load balancer, ou numa ponte que já existe, a regra é de quem chama.
- Apagar a API que criou um domínio derruba o endereço das outras que o usam.
- Os exemplos de cada módulo criam as peças do vizinho como recursos avulsos, então o apply real não prova os módulos juntos.
- Reabra cada ponto quando o caso dele aparecer:
  - um módulo por tipo, se a AWS juntar os dois numa só família de recursos, ou se o `api-gateway-rest` não couber na mesma forma de chamar;
  - a permissão e as regras de rede, se a permissão desligada ou a ponte que já existe virarem o caso comum, como ao chegar perto das 10 pontes por região, porque aí quem chama escreve quase tudo à mão;
  - a autorizadora fora do módulo, quando existir um autorizador genérico que o `jwt` não cubra;
  - o domínio, quando um precisar viver mais do que todas as APIs dele, e então ele ganha um módulo;
  - o namespace, quando um precisar existir sem cluster ECS, como para registrar o que não é ECS.
