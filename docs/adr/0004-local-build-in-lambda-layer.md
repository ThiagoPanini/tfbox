# Exceção de build na layer de Lambda

## Contexto

Os módulos não rodam shell na máquina de quem os chama ([regra 7 do padrão](../module-standard.md#regras)). A layer de Lambda parte de uma lista de requirements Python, e só há artefato depois de instalar esses pacotes. Sem o build, quem chama teria de montar o artefato à mão, que é o trabalho que o módulo existe para poupar.

## Decisão

`modules/aws/lambda-layer` pode construir o artefato com shell, na máquina que roda o Terraform, porque construir é o propósito do módulo. Era o único até a [reabertura](#reaberturas). As condições da exceção estão na regra 7: `terraform_data`, requisito de host documentado e idempotência provada pelo segundo `plan` do apply real.

## Consequências

- Quem usa a layer precisa de Python na máquina que roda o Terraform, inclusive na esteira.
- `modules/aws/lambda-function` fica fora da exceção: empacotar um diretório de código é declarativo e não precisa de shell.
- O `check:standard` só libera shell nos módulos com decisão registrada. Outro módulo que precise dele exige reabrir esta decisão, e não apenas ampliar a lista do check.

## Reaberturas

- **2026-12-25, por causa do `ecs-service`: mantida para a layer e estendida a um segundo módulo.** O [ADR-0006](0006-image-build-in-ecs-service.md) libera shell para construir a imagem do serviço e troca o critério: vale o artefato que o recurso principal exige, e não mais o propósito do módulo.
