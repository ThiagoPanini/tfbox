# A divisão da rede

## Contexto

O load balancer, o serviço ECS, a ponte da API, a função e o banco pedem subnets prontas. Uma subnet não muda de faixa no lugar, e a AWS não deixa um banco passar a outro grupo de subnets dentro da mesma rede. O que se decide no primeiro `apply` é, na prática, definitivo.

## Decisão

**São três camadas fixas, repetidas em cada zona.** A pública tem a rota do internet gateway. A privada só sai pelo NAT, e chega ao S3 e ao DynamoDB por endpoints de gateway. A isolada só tem a rota local, mesmo com o NAT ligado. A isolada existe desde o começo, mesmo sem banco, porque um banco não muda de camada depois.

**A faixa de uma subnet sai da camada e da letra da zona**, nunca da posição numa lista. A rede se divide em 4 camadas de 8 zonas, e a quarta camada fica livre. Acrescentar, tirar ou reordenar zonas não toca as subnets das outras. A chave no state é o nome da zona, inclusive com as faixas escritas à mão.

**O NAT nasce desligado.** Ele custa de US$ 36 a US$ 72 por mês, parado. Sem ele, uma tarefa numa subnet pública com IP próprio tem internet por US$ 3,65, e o NAT só empata com 10 tarefas em `us-east-1` e com 20 em `sa-east-1`.

**Os endpoints e a role do registro de conexões ficam no módulo.** Só cabe um endpoint por serviço em cada rede, então ele é da rede, e não de uma aplicação. A role nasce e some com o registro e só serve a ele. É a primeira role criada por um módulo que não é o `iam-role`.

**Os outputs de subnet esperam as rotas delas.** A subnet existe antes da saída, e um serviço que começa nesse intervalo não puxa a imagem. Com o `depends_on` nos outputs, todo vizinho espera sem ninguém escrever ordem. O `vpc_id` não espera nada, para um security group nascer junto com a rede.

**Os vizinhos ficam com o que é deles.** O módulo entrega subnets, tabelas de rota e IDs. O grupo de subnets do banco é do módulo do banco, o security group de cada aplicação é do módulo dela, e peering, VPN e Transit Gateway têm dono e ciclo de vida próprios, ligados por rotas escritas nas tabelas dos outputs.

## Alternativas recusadas

- **NAT regional.** Cobra por zona, como um NAT em cada uma, troca de IP sozinho e leva até 60 minutos para chegar a uma zona nova.
- **Uma tabela de rota privada só.** Passar de um NAT a um por zona deixaria as subnets sem rota no meio do `apply`.
- **Faixa pela posição da zona na lista.** Acrescentar uma zona ou mudar a ordem recriaria subnets em uso, ou falharia por conflito.
- **Um módulo à parte para os endpoints.** Eles pedem as subnets, as tabelas e a faixa da rede, e não têm ciclo de vida próprio.

## Consequências

- Trocar a faixa da rede recria tudo o que está dentro. Para mudar de faixa, cria-se outra rede ao lado.
- Cabem 8 zonas. Local Zones e Wavelength ficam de fora, porque a letra não as distingue.
- `depends_on = [module.vpc]` num vizinho adia os data sources dele para o `apply`. O comentário de abertura avisa.
- Nem o apply real prova o tráfego pelo NAT, o S3 por dentro, a entrega do registro ou o acesso de uma função a um banco, porque nada roda nas redes de teste.
- Reabra cada ponto quando o caso dele aparecer:
  - uma quarta camada ou mais zonas, se as três camadas de 8 não bastarem;
  - o NAT regional, se o defeito do modo manual for corrigido e houver um caso com muitas zonas;
  - o NAT desligado por padrão, se quase toda chamada o ligar.
