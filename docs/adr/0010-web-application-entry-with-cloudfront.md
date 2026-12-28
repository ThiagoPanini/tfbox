# A entrada de uma aplicação web pelo CloudFront e quem escreve cada ligação

## Contexto

Um site, uma aplicação e uma API podem ficar num endereço só, atrás de uma distribuição do CloudFront. A distribuição liga peças de outros donos: o bucket, o load balancer, a API, o certificado, a zona de DNS e a web ACL do WAF. Algumas ligações são um recurso que a AWS guarda inteiro, como a política de um bucket. Outras são uma regra igual para qualquer distribuição, como a entrada do CloudFront no security group do load balancer. E a AWS aceita uma função só por evento em cada caminho.

## Decisão

**Cada peça tem um dono só**, e os módulos trocam valores simples (ADR-0007):

- **`cloudfront-distribution`** escreve o que é da distribuição: o controle de acesso ao bucket, a origem em VPC, as funções, a política de cabeçalhos, a entrega do log e, quando recebe o ID da zona, os registros de DNS dela, como o [ADR-0008](0008-app-record-ownership.md) pede de uma aplicação com destino próprio.
- **O dono do bucket grava a política**, com o documento que a distribuição devolve em `s3_bucket_policies`: a AWS troca a política inteira a cada gravação.
- **O dono do load balancer escreve a regra** que libera o CloudFront no security group: ela é a mesma para toda distribuição.
- **A web ACL do WAF tem módulo próprio, o `waf-web-acl`, e quem a liga é o módulo do recurso protegido**: a distribuição e o load balancer recebem `web_acl = { arn }`, e o `waf-web-acl` não recebe o ARN do recurso que protege.
- **O plano de preço fixo e o segredo que protege uma API ficam fora.** A distribuição manda à origem os cabeçalhos que recebe. Quem chama guarda o segredo.

**Uma função só por caminho, gerada.** Ela redireciona, roda o código de quem chama e reescreve o endereço, nessa ordem.

## Alternativas recusadas

- **Receber a origem em VPC pronta.** Cada distribuição cria a sua, sem custo próprio, e o módulo consegue trocá-la num `apply` só.
- **O módulo gravando a política do bucket.** Apagaria o que o dono já tem nela, e duas distribuições no mesmo bucket brigariam pela mesma política.
- **SPA por página de erro.** As páginas de erro valem para a distribuição inteira: a API que responde 404 passaria a responder 200 com uma página.
- **Políticas de cache próprias.** A conta aceita só 20 de cada tipo, os planos de preço fixo mais baratos as recusam, e o papel de teste teria de alcançá-las. Quem precisa de uma passa o ID.

## Consequências

- Publicar um site pede o módulo e a política no bucket. Sem ela, tudo responde 403, e o `plan` não avisa.
- Um load balancer interno precisa de uma regra no security group dele, escrita uma vez para todas as distribuições.
- No load balancer, quem espera a web ACL são as regras de entrada do security group dele, e não os listeners. O Terraform força `create_before_destroy` em tudo de que depende um recurso que o tem, e um serviço tem recursos assim sobre o ARN do listener: a associação nova seria criada antes de a antiga ser apagada, e a exclusão, que só leva o ARN do load balancer, tiraria a nova.
- O código de quem chama roda dentro da função do módulo, e um erro nele derruba o caminho inteiro.
- A API continua aberta no endereço dela. Fechá-la pede um cabeçalho secreto e uma função autorizadora, que são de quem chama.
- Reabra esta decisão quando a AWS aceitar mais de uma função por evento num caminho, ou quando chegar perto das 25 origens em VPC por conta, que é quando reusar uma passa a valer.
