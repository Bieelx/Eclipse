# Eclipse

Navegador nativo para macOS, escrito em Swift e SwiftUI, com WebKit do sistema. Organiza navegação em abas verticais, Essentials e Spaces com dados de sites separados.

**Vai continuar o desenvolvimento? Leia [CONTINUITY.md](CONTINUITY.md) primeiro.** Esse documento explica estado atual, decisões, riscos, verificações e próximos passos.

## Estado do projeto

Versão configurada: **0.10.0**. Target e scheme principais: `Browser`. Aplicativo gerado: `Eclipse.app`. Deployment target: **macOS 26.0**; Swift **6.0**.

O código já ultrapassou o MVP inicial: inclui biblioteca, histórico, favoritos, janelas privadas, split view, gerenciador próprio de senhas e extensões. Presença no código não significa validação completa em uso real. Não há integração com Senhas da Apple: o macOS reserva isso a navegadores aprovados pela Apple. Passkeys funcionam por um autenticador próprio (`Passkeys.swift`): Touch ID, chaves P-256 no keychain de login, sem sincronização.

Inventário atualizado em **13/10/2026**, com base nos arquivos do projeto. Ambiente observado: macOS 27.0.1 e Xcode 27.0. Execução em macOS 26 ainda precisa de validação.

## Requisitos e execução

- Mac com macOS compatível com o deployment target.
- Xcode completo com SDK adequado às APIs usadas; ambiente atual usa Xcode 27.0.
- Command Line Tools selecionadas para o Xcode.
- Python 3 para alguns diagnósticos; `check-zap.sh` usa `/opt/homebrew/bin/python3` explicitamente.

Não há instalação de dependências por npm, Go ou CocoaPods no fluxo atual. O projeto usa frameworks do sistema.

```sh
# Na raiz do repositório
./scripts/build.sh
open build/DerivedData/Build/Products/Debug/Eclipse.app
```

Ou abra `Browser.xcodeproj`, selecione o scheme `Browser` e execute pelo Xcode.

```sh
# Build Release
./scripts/build.sh Release

# Instalador local: dist/Eclipse-<versão>.dmg
./scripts/build.sh dmg

# Mesmo, mudando a versão antes (número de build +1)
./scripts/build.sh dmg 3.1

# Só mudar a versão
./scripts/build.sh version 3.1
```

O DMG permite copiar o aplicativo para Applications. A instalação não depende da pasta do código. **Debug e Release compartilham identificador e dados: não execute ambos simultaneamente.**

O empacotador atual não comprova notarização. Se a build falhar, nenhum DMG é gerado. Detalhes no guia de continuidade.

## Recursos presentes

| Área | Implementação atual |
|---|---|
| Navegação | Endereço e busca na sidebar, voltar/avançar, recarregar, abrir arquivo, links HTTP/HTTPS externos |
| Abas | Abas verticais, Essentials, pins, pastas, duplicação, reabertura, mover entre Spaces e descarregamento de abas |
| Spaces | Nome, aparência e avatar; armazenamento de sites separado por Space; atalhos e gestos |
| Interface | SwiftUI, materiais nativos, sidebar redimensionável, modo foco, biblioteca integrada e split view |
| Biblioteca | Histórico, favoritos, abas arquivadas, páginas abertas e acesso a configurações |
| Busca | Abas abertas, favoritos/histórico, palavras-chave e sugestões configuráveis; sugestões desativadas em navegação privada |
| Downloads | Lista, progresso e ações de pausa/retomada; ciclo completo ainda precisa de teste manual |
| Páginas | Busca no texto, leitura, tradução, impressão, PDF, arquivo web, captura e código-fonte |
| Mídia | Indicador de áudio, silenciar aba, mini player e picture in picture |
| Aparência de sites | CSS por site, escurecimento, transparência, seleção de elementos e temas prontos opcionais |
| Privacidade | Janelas privadas, permissões por site, bloqueio de rastreadores, limpeza de parâmetros de links e dados ao sair |
| Senhas próprias | Cofre criptografado, importação CSV, preenchimento, salvar/atualizar e códigos TOTP |
| Extensões | Instalação de arquivos e fontes Chrome/Firefox sobre WKWebExtension; compatibilidade depende da extensão |
| Idiomas | Preferência de idioma do aplicativo: sistema, português do Brasil e inglês |
| DNS | Geração de perfil DNS-over-HTTPS para instalação pelo macOS; efeito no Mac inteiro |

Há também um recurso opcional de resumo de página em `PageAssistant.swift`, dependente de FoundationModels e Apple Intelligence. Seu funcionamento real ainda não foi validado no registro consolidado.

## Atalhos principais

`⌘` = Command; `⌥` = Option; `⇧` = Shift; `⌃` = Control.

| Ação | Atalho |
|---|---|
| Nova aba / endereço | ⌘T / ⌘L |
| Fechar / reabrir aba | ⌘W / ⇧⌘T |
| Janela privada | ⇧⌘N |
| Voltar / avançar / recarregar | ⌘[ / ⌘] / ⌘R |
| Fixar ou desafixar | ⌘D |
| Favorito | ⇧⌘D |
| Alternar sidebar | ⌘S |
| Selecionar aba | ⌘1–9; 9 seleciona a última |
| Selecionar Space | ⌃1–9 |
| Space anterior / próximo | ⌥⌘← / ⌥⌘→ |
| Criar Space | ⌃⌘N |
| Histórico / favoritos | ⌘Y / ⌥⌘B |
| Buscar na página / próxima ocorrência | ⌘F / ⌘G |
| Leitura / tradução | ⇧⌘R / ⌥⌘T |
| Split view | ⌥⌘\ |
| Picture in picture | ⌥⌘P |
| Remover elementos / transparência seletiva | ⌥⌘E / ⌥⇧⌘E |
| Imprimir / salvar arquivo web | ⌘P / ⌥⌘S |
| Captura visível / página inteira | ⌥⌘3 / ⌥⌘4 |
| Código-fonte / abrir arquivo | ⌥⌘U / ⌘O |
| Configurações | ⌘, |

Os menus do aplicativo e `Browser/BrowserApp.swift` são a referência para atalhos adicionais.

## Importação e exportação

**Novo: [transferência criptografada entre Macs](docs/mac-transfer.md)**. Escolha espaços e inclua opcionalmente senhas/TOTP. Copie no Mac de origem, cole e confira no destino. Preserva dados existentes. A versão 0.9.0 também inclui atualizador Sparkle; a primeira instalação ainda é manual.

- **Zen:** importador de Spaces, Essentials, pins, pastas e abas. Adiciona Spaces, sem substituir os existentes.
- **Favoritos e histórico:** caminhos para Zen/Firefox, navegadores Chromium e Safari em `Importers.swift`. Safari pode exigir acesso completo ao disco; HTML é uma alternativa para favoritos.
- **Senhas:** importação CSV para o cofre próprio. Isso não equivale a integração automática com Senhas da Apple.
- **Spaces:** exportação/importação `.eclipsespace`, sem transferir logins.

A migração de abas preserva URLs, não o histórico completo de voltar/avançar nem estado de formulários. Pastas aninhadas do Zen são achatadas. Não há promessa de transferência completa de cookies, extensões, configurações ou sessões autenticadas.

[Inventário histórico do Zen](docs/zen-migration.md) descreve formatos e investigação inicial. As afirmações antigas de ausência de histórico, favoritos ou cofre próprio foram superadas pelo código atual.

## Dados locais e segurança

Pasta principal: `~/Library/Application Support/Browser/`.

| Dado | Local / formato |
|---|---|
| Sessão, abas e layout | `session.json`, conteúdo protegido por `SecureStorage` em uso normal |
| Histórico, favoritos, arquivo | `History.bin`, `Bookmarks.bin`, `Archive.bin` |
| Senhas próprias | `Passwords.bin` |
| Permissões e estilos | Arquivos próprios junto da sessão, incluindo `SitePermissions.bin` e `RemovedElements.bin` |
| Espelho de cookies | `SessionCookies/` |
| Ícones | `Icons/` |
| Extensões | `extensions.json` e `Extensions/`; não cobertos pela criptografia do cofre |
| Preferências | UserDefaults do aplicativo |
| Dados mantidos pelo WebKit | Armazenamento gerenciado pelo sistema, separado por Space |

`SecureStorage` usa AES-256-GCM e chave no Keychain, serviço `Eclipse Safe Storage`. O sufixo `.json` não significa texto legível. Negação de acesso à chave não deve sobrescrever os dados existentes. As builds usam Apple Development com identidade estável para preservar o acesso após recompilar. A primeira abertura após migrar de uma build ad hoc pode exigir autorizar novamente o item existente (Sempre Permitir). Não apague a chave: ela protege os dados já salvos.

Essa proteção não cifra todos os dados do WebKit nem os recursos das extensões. O projeto não está configurado com App Sandbox. Antes de testar migrações ou limpeza, proteja o perfil existente; copiar arquivos criptografados sem preservar acesso à chave não garante recuperação.

## Estrutura do repositório

```text
Browser/
  BrowserApp.swift          Entrada, cenas, comandos e atalhos
  Model/                   Navegação, persistência e serviços
  Views/                   Interface SwiftUI
  Debug/Snapshot.swift     Capturas e verificações isoladas
  Resources/               Regras de rastreadores e temas de sites
  Localizable.xcstrings    Catálogo de traduções
  icon.icon/               Ícone do aplicativo
Browser.xcodeproj/         Projeto e schemes Xcode
Config/                   Info.plist e entitlements
scripts/                  Build, checks, capturas e empacotamento
scripts/fixtures/         Dados sintéticos para testes
docs/                     Inventário histórico de migração
README.md                 Visão geral e uso
CONTINUITY.md             Estado técnico e roteiro para continuar
```

Artefatos de build, ferramentas locais e referências visuais ficam fora de novos commits. As regras do workspace também ocultam essas pastas no explorador do VS Code. Ignorar arquivos não apaga versões presentes no histórico Git.

## Verificação

Execute apenas os checks relevantes à mudança. Os checks visuais precisam do build Debug.

```sh
./scripts/check-address.sh
./scripts/check-zen.sh
./scripts/check-passwords.sh
./scripts/check-secure-storage.sh
./scripts/check-language.sh

# Exigem aplicativo compilado e sessão gráfica
./scripts/check-motion.sh
./scripts/check-zap.sh

# Captura com sessão temporária
./scripts/snapshot.sh /tmp/eclipse.png scripts/fixtures/ui-session.json
```

As capturas ajudam a conferir layout e conteúdo, mas não reproduzem fielmente todos os materiais de vidro. `BROWSER_SESSION` é um mecanismo Debug para sessão temporária, com persistência sem criptografia e sem acesso ao Keychain nesse caminho. Use apenas fixtures sintéticas.

## Limites conhecidos

- Sem Senhas da Apple nem as passkeys salvas nelas (exigem aprovação da Apple para navegadores). Use o cofre próprio, importando o CSV exportado do app Senhas.
- Passkeys do Eclipse ficam só neste Mac (keychain de login, sem sync nem iCloud) e usam atestação "none"; sites que exigem atestação de hardware recusam. Em sites com login por passkey no campo de usuário (`mediation: "conditional"`), as contas aparecem no menu sob o campo, só na página principal.
- Extensões não têm compatibilidade universal; native messaging não é suportado (a extensão Senhas do iCloud não funciona).
- Há exceções de API privada para picture in picture e transparência, documentadas em `CONTINUITY.md`.
- Múltiplas janelas normais ainda não estão implementadas; existem janelas privadas.
- Tradução, notificações, geolocalização, exportações e importações reais ainda precisam de testes manuais específicos.
- Versão 1.0 é metadata do projeto, não certificação de estabilidade ou distribuição pública.

## Documentação e créditos

- [Continuidade do desenvolvimento](CONTINUITY.md)
- [Inventário histórico de migração](docs/zen-migration.md)

Os temas de sites usam recursos de **Zen Internet / Transparent Zen**, sob licença MIT. A licença acompanha o código em [site-themes-LICENSE.txt](Browser/Resources/site-themes-LICENSE.txt). Isso não define uma licença geral para todo o projeto; não há arquivo `LICENSE` geral na raiz.
