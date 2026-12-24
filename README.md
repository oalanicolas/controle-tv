# Controle TV

Controle remoto universal nativo para iPhone, feito em SwiftUI, para TVs **Samsung (Tizen)** e **LG (webOS)**. Interface em português do Brasil, com visual de controle físico escuro e resposta tátil em todos os botões.

## Recursos

- Descoberta automática das TVs na rede Wi-Fi: varredura unicast da sub-rede /24 e Bonjour, sem precisar de entitlement de multicast.
- Adição manual por IP, com endereço MAC opcional para ligar a TV por Wake-on-LAN.
- Direcional (D-Pad), touchpad, volume, canal, mídia, entrada, teclado, teclado numérico e atalhos para apps de streaming.
- Widgets, Tela Bloqueada e Central de Controle enviam comandos sem abrir o app; reconexão automática quando a TV cai da rede (v1.6.1).
- Controle híbrido local + nuvem (v1.1): quando o iPhone está no 5G ou em outra rede, os comandos passam pela nuvem, se a conta estiver conectada.

## Protocolos

| Protocolo | Uso |
| --- | --- |
| Samsung Tizen (WebSocket `wss://…:8002`, reserva `ws://…:8001`) | Teclas do controle, texto, abrir apps, lista de apps instalados (`ed.installedApp.get`) |
| LG webOS SSAP (`wss://…:3001`, reserva `ws://…:3000`) | Registro com `hello` + `register`, volume, mídia, entradas, apps, ponteiro/touchpad, teclado |
| Samsung SmartThings REST API | Controle pela nuvem: energia, volume, mudo, canal, entrada, mídia, navegação (`samsungvd.remoteControl`) e apps |
| LG ThinQ Connect API | Conexão da conta LG pela nuvem. A LG documenta essa API para eletrodomésticos; comandos de TV que ela não oferece mostram o aviso "Esse comando precisa do Wi-Fi local". |

## Segurança na rede local

As TVs usam certificados autoassinados. O app fixa o certificado de cada TV (e não do endereço IP) no primeiro pareamento aceito (Trust-On-First-Use, impressão digital SHA-256) e bloqueia a conexão se o certificado mudar, com opção de confiar novamente. Só endereços IPv4 privados da rede local são aceitos.

Depois que o certificado é fixado, o app não volta para a conexão sem criptografia (`ws://`), que fica reservada a TVs antigas sem TLS.

As chaves de pareamento das TVs e os tokens pessoais (PAT) do SmartThings e do LG ThinQ ficam no Chaveiro do iOS, nunca em texto aberto.

Se o roteador trocar o IP de uma TV salva, o app a procura na rede pelo identificador ou pelo MAC e atualiza o endereço sozinho.

## SmartThings

- **Token pessoal (PAT):** rápido para testar, mas a Samsung o limita a 24 horas.
- **Login permanente (OAuth):** exige registrar um *API Access App* no [console da Samsung](https://developer.smartthings.com/docs/service-integrations/app-setup), com as permissões `r:devices:*` e `x:devices:*` e um endereço de retorno `https` de um domínio seu. A página não precisa existir: o app intercepta o retorno antes de carregá-la. Informe o Client ID, o Client Secret e o endereço em *Contas na Nuvem*. Eles ficam no Chaveiro do iPhone; nunca os coloque no repositório.

## Como compilar

1. Abra `ControleTV.xcodeproj` no Xcode 16 ou mais recente.
2. Em *Signing & Capabilities*, escolha seu time de desenvolvimento.
3. Rode no simulador ou em um iPhone com iOS 17 ou mais recente.

Testes:

```bash
xcodebuild -project ControleTV.xcodeproj -scheme ControleTV \
  -destination 'platform=iOS Simulator,name=<seu simulador>' test
```

Para instalar em um iPhone físico, informe o identificador do aparelho:

```bash
DEVICE_ID=<identificador-do-iphone> ./scripts/build-verify.sh
```

### Argumentos de demonstração

Para capturas de tela no simulador: `--demo-ui`, `--demo-touchpad`, `--demo-discovery`, `--demo-cloud` e `--demo-cloud-remote`.

## Licença

MIT © 2026 Alan Nicolas
