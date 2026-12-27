# Quem cria o registro DNS de cada aplicação

## Contexto

Com o `route53-zone`, o tfbox passa a ter a zona, o `load-balancer` e o `ecs-service`. Publicar um endereço pede um registro DNS, e ele podia nascer na zona, no serviço ou no projeto de cada aplicação. O registro é um por endereço, e não um por serviço: num Application Load Balancer, vários serviços dividem o mesmo endereço, separados por caminho.

## Decisão

- **Aplicações atrás do mesmo load balancer:** um registro curinga na zona, como `*.apps.example.com`, com alias para o load balancer. Uma aplicação nova só declara o endereço dela no `ecs-service`, e nada muda na zona.
- **Aplicação com destino próprio**, como uma API ou um CDN: o registro fica no projeto dela, escrito com o ID da zona (`zone_id`).
- **A zona guarda o que é do domínio:** e-mail, verificações de terceiros, delegações e o curinga, no mapa `records`.

O `ecs-service` não cria registro e não muda.

## Alternativas recusadas

- **O `ecs-service` criando o registro.** Dois serviços no mesmo endereço planejam, sem erro nenhum, dois registros iguais, e o segundo falha no `apply`. O serviço também passaria a precisar de permissão no Route 53 e do ID da zona.
- **Um módulo só de registro.** Seria um invólucro de um recurso, sem nada que o `aws_route53_record` já não faça.

## Consequências

- O curinga deixa de responder por um nome assim que esse nome ganha um registro próprio, de qualquer tipo. A introdução do módulo avisa.
- O curinga cobre um nível só e pede um certificado curinga. O registro de validação do certificado é de quem cria o certificado, e não do mapa `records`.
- Uma aplicação com destino próprio precisa de permissão para escrever na zona.
- Reabra esta decisão quando um serviço precisar de um registro que o curinga não atenda, como serviços atrás de load balancers diferentes sob o mesmo nome, e escrever cada um no projeto virar trabalho repetido.
