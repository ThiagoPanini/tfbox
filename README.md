<div align="center">
  <img src="docs/imgs/logo-tfbox.png" width="200" alt="Logo do tfbox">
</div>

# tfbox

Módulos Terraform para AWS, seguros por padrão e com versão própria. Cada versão passa por um apply real na AWS antes de sair.

## Módulos

| Módulo | O que cria |
| --- | --- |
| [`dynamodb-table`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95dynamodb%E2%80%92table) | Tabela DynamoDB protegida contra exclusão e com backup contínuo e, opcionalmente, índices globais, stream, TTL, teto de consumo, chave KMS, política de acesso e diagnóstico de throttling |
| [`ecs-cluster`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95ecs%E2%80%92cluster) | Cluster ECS, com capacity providers associados e estratégia padrão de capacidade |
| [`ecs-service`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95ecs%E2%80%92service) | Serviço ECS no Fargate a partir de uma imagem ou da pasta do código, com grupo de logs e, opcionalmente, security group, escala automática e entrada por um load balancer |
| [`iam-role`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95iam%E2%80%92role) | Role de IAM, com políticas escritas como arquivos de template |
| [`lambda-function`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95lambda%E2%80%92function) | Função Lambda a partir de um diretório de código, com grupo de logs e agendamento opcional |
| [`lambda-layer`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95lambda%E2%80%92layer) | Layer de Lambda a partir de uma lista de requirements do Python |
| [`load-balancer`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95load%E2%80%92balancer) | Application ou Network Load Balancer para vários serviços, com HTTPS, redirecionamento do HTTP e, opcionalmente, security group, logs e endereços fixos |
| [`sns-topic`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95sns%E2%80%92topic) | Tópico SNS, padrão ou FIFO, com as assinaturas |
| [`sqs-queue`](https://github.com/ThiagoPanini/tfbox/wiki/aws%E2%88%95sqs%E2%80%92queue) | Fila SQS, padrão ou FIFO, com fila de mensagens mortas opcional |

O link leva à página do módulo na Wiki, com as decisões de desenho, as entradas, as saídas e o changelog.

## Como usar

```hcl
module "orders_queue" {
  source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/sqs-queue/v1.0.0"

  name = "orders"
}
```

O `ref` é a tag da versão, sempre no formato `aws/<módulo>/vX.Y.Z`. Ela contém só aquele módulo, então o `source` não leva subdiretório (`//modules/aws/sqs-queue`). As versões publicadas estão nos [releases](https://github.com/ThiagoPanini/tfbox/releases).

Os módulos exigem Terraform 1.15 ou mais novo. A versão mínima do provider AWS, sempre da 6 em diante, está na página de cada um.
