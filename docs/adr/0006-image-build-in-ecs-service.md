# Build de imagem no serviço ECS

## Contexto

Um serviço ECS só existe com uma imagem de contêiner, e quem tem só o código precisa construí-la, criar um repositório no ECR e enviá-la antes do primeiro `apply`. Construir exige executar um Dockerfile, e a [regra 7 do padrão](../module-standard.md#regras) só permitia shell quando construir era o propósito do módulo, o que valia só para a layer de Lambda ([ADR-0004](0004-local-build-in-lambda-layer.md)). O propósito do `ecs-service` é o serviço, e a imagem é o artefato que ele exige.

## Decisão

`modules/aws/ecs-service` pode construir a imagem com shell, na máquina que roda o Terraform. O critério da regra 7 muda para os dois módulos: shell só para construir o artefato que o recurso principal exige, quando não há caminho declarativo, numa lista fechada de módulos, cada um com decisão registrada. As condições continuam as mesmas: `terraform_data`, requisito de máquina no comentário de abertura e idempotência provada pelo segundo `plan` do apply real.

O build é opcional. Quem já tem imagem pronta passa a referência dela, e nada roda na máquina.

**O módulo constrói a imagem, em vez de recebê-la de um módulo irmão**, para se bastar: quem chama aponta para a pasta do código, como na `lambda-function`, sem chamar um segundo módulo nem ligar os dois. Uma layer serve a várias funções e por isso tem módulo próprio. A imagem construída aqui é de um só serviço, e o repositório nasce e morre com ele.

**No modo build, a máquina que roda `apply` precisa de:**

- Docker com Buildx, com o daemon ativo;
- `python3`;
- acesso ao ECR e aos registros de onde o Dockerfile puxa imagens;
- emulação, se o Dockerfile executa comandos numa arquitetura que não é a da máquina.

Ela não precisa da AWS CLI nem de um `docker login` anterior: o módulo faz o login com uma credencial efêmera, que não vai para o state. O `plan` não precisa de Docker.

## Alternativas recusadas

- **O provider de Docker.** A imagem some do state quando o daemon local não a tem, então o `plan` feito em outra máquina propõe construir de novo. O login também não cabe num módulo: ou quem chama escreve um bloco `provider` na raiz, porque a regra 4 o proíbe no módulo, ou o token vai para o state.
- **O CodeBuild.** Tira o Docker da máquina, mas acrescenta a cada serviço um projeto, uma role, um bucket para o código e os logs do build.

## Consequências

- Quem usa o modo build precisa de Docker onde roda o `apply`, inclusive na esteira. Onde ele roda é decisão de quem usa o módulo.
- Dois serviços que apontam para a mesma pasta constroem e guardam uma imagem cada um. Para dividir a mesma imagem, ela é construída fora do módulo e passada por referência.
- O `check:standard` só libera shell nos dois módulos da lista. Um terceiro exige outra decisão registrada, e não apenas ampliar a lista do check.
