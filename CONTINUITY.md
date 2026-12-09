# Eclipse — leia primeiro para continuar

Atualizado em **09/12/2026**. Este arquivo é o ponto de entrada técnico para qualquer pessoa que retome o projeto.

## Transferência entre Macs — 2026-12-09

- `ProfileTransfer.swift`: formato versionado, PBKDF2-HMAC-SHA256 (600.000 iterações), AES-GCM, limites e validação antes de aplicar; novos IDs preservam referências internas.
- `BrowserStore+Transfer.swift` e `TransferSettingsView.swift`: seleção dos espaços, cofre global opcional com autenticação local, cópia criptografada, prévia e importação preservando contas existentes. Recibos em `TransferReceipts.bin` impedem repetição do mesmo pacote.
- `TransferTransaction.swift`: journal `Transfer.pending` cifrado com a chave local, rollback antes de ler/gravar dados e lock compartilhado com SecureStorage. Memória muda somente após commit. Falha de recuperação na carga bloqueia salvamento da sessão até reiniciar.
- O cofre é revalidado no disco antes da confirmação. Clipboard não substitui conteúdo copiado durante autenticação/criptografia. TOTP rejeita parâmetros inseguros no parser compartilhado.
- `AppUpdates.swift`, Sparkle 2.10.1 e `scripts/release.sh`: feed e DMG assinados, verificados contra a chave pública embarcada. Chave privada no login Keychain, conta `local.browser.Browser`, sem exportação para o repositório.
- Assinatura usa a identidade Apple Development disponível, equipe `CS4VHJL8D7`; equipe anterior não tinha chave privada utilizável. Release desativa injeção de entitlements de depuração. Não há Developer ID nem notarização.
- Debug com `BROWSER_SESSION` não executa limpeza de dados WebKit ao sair; seleção da tela do snapshot usa defaults voláteis.
- Checks: transfer (inclui concorrência, journal protegido e recuperação), passwords, secure-storage, zen, transfer-app e language. Captura sintética em `build/transfer-preview.png`. Distribuição e instruções: [docs/mac-transfer.md](docs/mac-transfer.md).
- Limites: sites exigem novo login; não transfere cookies, passkeys, extensões, avatares ou biblioteca. Versões anteriores à 0.9.0 exigem instalação manual inicial. Autorização biométrica real e instalação de atualização entre dois Macs ainda precisam de validação manual.
- Alterações anteriores do workspace foram preservadas separadamente da entrega.

## 1. Comece aqui

1. Leia este documento inteiro e depois o [README](README.md).
2. Confira `git status --short` e o diff dos arquivos envolvidos no pedido atual.
3. Leia os modelos, os consumidores e os checks relevantes antes de editar.
4. Preserve mudanças existentes. O workspace contém várias alterações funcionais ainda não commitadas.
5. Faça a menor mudança que resolve a causa e valide o fluxo afetado.
6. Atualize este guia com resultado, evidência, limitações e próximo passo concreto.

Não interprete itens de documentos antigos como tarefas atuais sem conferir o código. Histórico, favoritos, busca na página, split view, extensões e cofre próprio já existem.

## 2. O que temos hoje

**Eclipse** é um navegador pessoal nativo de macOS. Usa Swift, SwiftUI, AppKit e o WebKit do sistema. Não é um projeto Go, apesar do contexto do editor poder exibir ferramentas Go.

| Item | Estado |
|---|---|
| Aplicativo | `Eclipse.app` |
| Projeto / scheme principal | `Browser.xcodeproj` / `Browser` |
| Bundle identifier principal | `local.browser.Browser` |
| Versão configurada | `0.9.0`, build `19` |
| Swift / deployment target | `6.0` / macOS `26.0` |
| Ambiente observado nesta revisão | macOS `27.0.1` (`26A434`), Xcode `27.0` (`27A266a`) |
| Runtime macOS 26 | Ainda não validado |
| Remoto Git | `https://github.com/Bieelx/Eclipse.git` |
| Distribuição | Script de DMG local; notarização não estabelecida |

A fase inicial entregou sidebar, abas, Spaces e restauração. O código atual acrescenta biblioteca, ferramentas de página, extensões, senhas próprias, mídia, temas e janelas privadas. A prioridade é validar e estabilizar esses fluxos.

## 3. Escopo desta revisão documental

- README refeito em português com inventário e instruções de uso.
- Guia de continuidade consolidado, removendo contradições entre fases antigas e estado atual.
- Pastas de ferramentas e `inspiracao/` ignoradas pelo Git e ocultas no workspace do VS Code.
- Quatro imagens de `inspiracao/` retiradas do índice Git com `git rm --cached`; cópias locais preservadas.
- Versões anteriores de README e deste guia preservadas em `.local/documentation-backups/`, fora do Git.
- Nenhuma implementação Swift alterada nesta revisão.

Ocultação significa organização local e exclusão de novos commits. Não remove arquivos do disco nem do histórico. O recurso de resumo do navegador continua no código; ocultar ferramentas de desenvolvimento não equivale a desativar funcionalidades do produto.

## 4. Arquitetura e fluxo principal

```text
BrowserApp → BrowserRoot → BrowserWindow / Sidebar / LibrarySidebar
                   ↓
              BrowserStore
                   ↓
          Space → BrowserTab → WKWebView
                   ↓                ↓
          Session + SessionFile   WebViewDelegate
                   ↓                ↓
             SecureStorage      permissões, downloads e navegação
```

### Entrada e janelas

`Browser/BrowserApp.swift` define a janela principal, janelas privadas, configurações, extensões, menus e atalhos. URLs HTTP/HTTPS externas abrem na Space ativa. `FocusedValues.browserStore` direciona comandos para a janela focada.

A janela principal usa uma cena `Window`. Janelas privadas usam `WindowGroup` e um `BrowserStore.makePrivate()`. Múltiplas janelas normais ainda não são um recurso entregue.

### Estado e navegação

- `BrowserStore.swift`: Spaces, seleção, inserção e fechamento, pins, restauração, biblioteca, split e descarregamento.
- `BrowserTab.swift`: estado observável de aba; criação lazy do WKWebView; observação de URL, título, progresso e navegação.
- `Space.swift`: organização das abas e `WKWebsiteDataStore(forIdentifier:)` separado por Space.
- `WebViewDelegate.swift`: popups, novas abas, diálogos, arquivos, downloads, permissões e falhas do processo web.
- `AddressInput.swift`: interpretação de URL/busca, palavras-chave e limpeza de parâmetros.
- `Session.swift`: estruturas persistidas e `SessionFile`; `Session+Live.swift`: conversão entre persistência e objetos vivos.

Restaurar uma sessão não deve carregar todas as páginas. Preserve carregamento lazy e não acesse uma propriedade que crie WKWebView apenas para consultar estado.

### Interface

- `BrowserWindow.swift`: composição da janela, painel de conteúdo, sidebar e split.
- `Sidebar.swift`: Essentials, pins, pastas, abas, Spaces, gestos e arraste.
- `CommandField.swift`: endereço, busca e sugestões.
- `LibrarySidebar.swift` e `LibraryPanes.swift`: navegação e painéis da biblioteca.
- `SettingsView.swift` e `PasswordsSettingsView.swift`: configurações gerais e cofre.
- `SiteSettingsPopover.swift`: permissões e aparência do site.
- `DownloadsPopover.swift`, `MiniPlayer.swift`, `PageOverlays.swift`: downloads, mídia e ferramentas sobre a página.
- `Theme.swift`: medidas, materiais e movimento compartilhados.

A sidebar contém o endereço. O modo foco permite ocultá-la. O histórico anterior registra uma otimização de animação: manter largura da página durante a transição e redimensionar ao concluir, evitando reflow a cada frame. Preserve esse comportamento ao alterar a biblioteca.

### Serviços por área

| Área | Arquivos em `Browser/Model/` |
|---|---|
| Biblioteca | `History.swift` |
| Importação | `ZenImport.swift`, `BrowserStore+ZenImport.swift`, `Importers.swift` |
| Criptografia e sessão | `SecureStorage.swift`, `Session.swift`, `Session+Live.swift`, `SessionCookies.swift` |
| Senhas e TOTP | `Passwords.swift`, `OneTimeCodes.swift` |
| Preferências e idioma | `BrowserSettings.swift`, `BrowserLanguage.swift` |
| Sites e privacidade | `SitePermissions.swift`, `TrackerBlocker.swift`, `EncryptedDNS.swift`, `WebNotifications.swift` |
| Estilos | `ElementZapper.swift`, `SiteThemes.swift` |
| Páginas | `PageTools.swift`, `Translator.swift`, `PageAssistant.swift` |
| Mídia | `PopOutPlayer.swift`, `NowPlaying.swift` |
| Ícones e avatares | `Favicons.swift`, `SpaceAvatars.swift` |
| Extensões | `Extensions.swift`, `ExtensionInstaller.swift`, `ExtensionAdapters.swift` |

`Browser/Localizable.xcstrings` contém traduções. `Browser/Resources/` inclui regras de rastreadores e temas. A pasta Browser é sincronizada pelo projeto Xcode; confira essa configuração antes de adicionar referências manuais no pbxproj.

## 5. Dados: o que preservar

Diretório principal: `~/Library/Application Support/Browser/`. Debug normal e Release usam os mesmos dados.

- `session.json`: abas, Spaces e layout; apesar do nome, protegido por `SecureStorage` em execução normal.
- `History.bin`, `Bookmarks.bin`, `Archive.bin`: biblioteca. Limites atuais: 20.000 entradas de histórico e 500 arquivadas.
- `Passwords.bin`: cofre próprio e preferências relacionadas.
- `SitePermissions.bin`, `RemovedElements.bin`: permissões e estilos persistidos.
- `SessionCookies/`: espelhos para restauração de cookies.
- `Icons/`: ícones persistentes; não substituir por cache descartável sem avaliar perda de ícones em abas lazy.
- `extensions.json` e `Extensions/`: registros e recursos de extensões, sem a criptografia de `SecureStorage`.
- UserDefaults: preferências de interface e configuração.
- WebKit: cookies, cache e armazenamento próprios, separados pelos identificadores de Space.

`SecureStorage` usa AES-256-GCM com chave no Keychain, serviço `Eclipse Safe Storage`. Conteúdo legado pode ser migrado ao formato selado. Negação de acesso ao Keychain não deve resultar em sobrescrever dados com uma sessão vazia.

O carregador de sessão preserva arquivo ilegível com nome `session.unreadable-<timestamp>.json`. Antes de editar migrações, percorra esse fluxo junto de `SecureStorage` e dos consumidores.

`BROWSER_SESSION` é uma substituição Debug para testes: aponta para outro arquivo, usa armazenamento sem criptografia e evita Keychain nesse caminho. Use fixtures sintéticas. Não presuma que isso isola automaticamente toda preferência do sistema ou todo serviço compartilhado.

Não registrar senhas, sementes TOTP, cookies ou conteúdo privado nos logs. Não testar migração diretamente sobre o único perfil disponível. Backup dos arquivos cifrados depende também de acesso à chave.

## 6. Limites de segurança e plataforma

### Cofre próprio versus Senhas da Apple

São fluxos diferentes. `Passwords.swift` implementa cofre próprio com importação CSV, preenchimento e salvar/atualizar. `OneTimeCodes.swift` implementa códigos de verificação. O histórico relata teste do menu de preenchimento numa página local; o check automatizado cobre parsing, host matching e TOTP, não todos os fluxos de autenticação.

Integração com Senhas da Apple e passkeys salvas no Mac foi abandonada em 2026-10-14. Tentativas: `ASAuthorizationPasswordProvider` (erro 1004; só domínios associados ao app), entitlement de passkeys para navegadores (exige conta de organização aprovada pela Apple), extensão Senhas do iCloud via native messaging (o macOS mata o `PasswordManagerBrowserExtensionHelper` com SIGKILL quando não é lançado por navegador aprovado, inclusive de um shell) e campos nativos AppKit com `contentType` (AutoFill do sistema não ofereceu as contas). O código desses experimentos, o target `PasswordProbe` e a documentação foram removidos. Caminho suportado: cofre próprio com importação do CSV exportado pelo app Senhas.

Passkeys (2026-10-16): em vez do entitlement, o Eclipse é o próprio autenticador. `Passkeys.swift` injeta um shim no mundo da página (todos os frames) que assume `navigator.credentials.create/get` com `publicKey` e fala com Swift por `WKScriptMessageHandlerWithReply`; Swift valida origem (https ou localhost) e RP ID, pede Touch ID/senha do Mac (`LAContext`), gera P-256 (CryptoKit) e guarda no keychain de login (service = RP ID, account = credential ID). `WebAuthn.swift` monta clientDataJSON, authenticatorData, COSE e attestationObject "none"; `scripts/check-passkeys.sh` cobre os formatos e a assinatura. Settings › Passkeys (aba própria, `PasskeysSettingsView.swift`) lista, detalha e apaga passkeys, e tem as opções "Usar passkeys do Eclipse" (desligado: o shim devolve o pedido ao WebKit via `FallbackError`) e "Sugerir nos campos de login". Antes do Touch ID aparecem folhas próprias para salvar ou escolher o passkey (`PasskeySheet`). Pedidos `conditional` ficam esperando em Swift; o menu de contas de `Passwords.swift` (mundo isolado, só frame principal) lista os passkeys daquela página e a escolha retoma o pedido. Clique do meio: no macOS 27 o WebKit informa `buttonNumber` 4 (máscara) em vez de 2; `WebViewDelegate.wantsBackgroundTab` aceita os dois, e links `target=_blank` também abrem em segundo plano. `BROWSER_MIDDLECLICK=1` no snapshot testa isso. Fluxo com Touch ID ainda precisa de teste manual num site real (ex.: webauthn.io).

### Exceções e cobertura

- O projeto usa hardened runtime em Release, mas não App Sandbox.
- PiP usa a preferência privada `allowsPictureInPictureMediaPlayback`, com proteção por `responds(to:)` e fallback.
- Transparência usa KVC privado `drawsBackground`, com guarda.
- Essas exceções têm registro de aceitação anterior; não ampliar o uso de APIs privadas sem avaliar a necessidade.
- Cifrar arquivos próprios não cifra todo o armazenamento mantido pelo WebKit.
- Janelas privadas usam armazenamento web não persistente; verificação manual de todos os efeitos colaterais ainda está pendente.
- DNS criptografado gera um perfil de sistema. Instalar esse perfil afeta o Mac, não apenas Eclipse.

## 7. Migração e extensões

### Migração

`ZenImport.swift` lê estruturas Zen, incluindo formato comprimido, e converte Spaces, Essentials, pins, pastas e abas. `BrowserStore+ZenImport.swift` aplica o resultado. Importação adiciona Spaces com novos identificadores; repetir pode duplicar conteúdo.

Só a URL atual é transferível como navegação comum. Não prometer restauração da pilha voltar/avançar, formulários ou sessão completa. Essentials globais podem ser replicadas por Space; pastas aninhadas são achatadas.

`Importers.swift` acrescenta favoritos/histórico de outros navegadores, HTML e exportação/importação de Space. Credenciais CSV seguem o cofre próprio. Cookies, storage de Gecko e extensões não equivalem a uma migração completa de login.

[docs/zen-migration.md](docs/zen-migration.md) é inventário histórico de uma inspeção real, com formatos e contagens daquela data. Afirmações como “não existe histórico” ou “o navegador não armazena senhas” ficaram desatualizadas. Use o código atual para decidir capacidade entregue.

### Extensões

`WKWebExtension` recebe recursos instalados por `ExtensionInstaller`, com adaptação de abas e Spaces. Compatibilidade deve ser comprovada por extensão e API; carregar o manifesto não garante funcionamento.

Native messaging não é suportado; a extensão Senhas do iCloud não funciona aqui (ver seção 6).

Compatibilidade (2026-10-14): o controlador de extensões usa o mesmo user agent Safari das abas (Bitwarden falhava ao detectar o navegador). `ExtensionManager.addCompatScript` grava `eclipse-compat.js` e um `eclipse-background.js` que o carrega antes do background original (service worker ou `background.scripts`; `background.page` não é coberto). Ele fornece substitutos inertes para `notifications`, `storage.managed` e eventos ausentes no WebKit. Com isso, Bitwarden (Chrome e Firefox) e 1Password (Chrome) iniciam o background; 1Password da Firefox Add-ons (usa `background.page`) não. Login e preenchimento nessas extensões ainda precisam de teste manual.

## 8. Build e ambiente

O PATH da sessão local não contém utilitários comuns. Use caminhos absolutos ou um PATH por comando. Não altere configuração global do shell para corrigir isso.

```sh
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"
./scripts/build.sh
./scripts/build.sh Release
```

Os scripts de build definem seu próprio PATH. `rg` não estava disponível nesta revisão; use `grep` e `find` quando necessário.

Saídas:

```text
build/DerivedData/Build/Products/Debug/Eclipse.app
build/DerivedData/Build/Products/Release/Eclipse.app
dist/Eclipse-3.1.dmg
```

Não executar Debug normal e aplicativo instalado juntos. Prefira snapshot com sessão descartável para verificar interface.

### Empacotamento

`./scripts/build.sh dmg [versão]` compila Release (log em `build/package-build.log`), verifica a assinatura e gera `dist/Eclipse-<versão>.dmg`. Falha de build interrompe sem gerar pacote. Com versão, altera `MARKETING_VERSION` e incrementa `CURRENT_PROJECT_VERSION` no projeto antes. `make-dmg.sh` foi incorporado ao `build.sh`.

## 9. Verificação por mudança

| Mudança | Check existente |
|---|---|
| URL, busca, parâmetros | `./scripts/check-address.sh` |
| Importador Zen | `./scripts/check-zen.sh` |
| CSV, host matching e TOTP | `./scripts/check-passwords.sh` |
| Criptografia | `./scripts/check-secure-storage.sh` |
| Idioma e traduções | `./scripts/check-language.sh` após build |
| Movimento | `./scripts/check-motion.sh` após build, sessão gráfica |
| Remover elementos | `./scripts/check-zap.sh` após build; usa servidor localhost |
| Interface | `./scripts/snapshot.sh /tmp/eclipse.png scripts/fixtures/ui-session.json` |
| Memória | Ler `scripts/measure-memory.sh` antes de executar; incluir processos WebKit na análise |

Para código Swift alterado, execute build e o check correspondente. Lógica nova não trivial precisa de uma verificação pequena que falhe se o comportamento quebrar. Não criar framework de testes para ajustes simples.

Snapshots usam `Browser/Debug/Snapshot.swift`. Há hooks para biblioteca, split, busca, leitura, estilos, gestos e extensões; consulte comentários do script. Exemplos:

```sh
BROWSER_LIBRARY=settings:appearance ./scripts/snapshot.sh /tmp/eclipse-settings.png scripts/fixtures/ui-session.json
BROWSER_SPLIT=1 ./scripts/snapshot.sh /tmp/eclipse-split.png scripts/fixtures/ui-session.json
BROWSER_FIND=1 ./scripts/snapshot.sh /tmp/eclipse-find.png scripts/fixtures/ui-session.json
```

Materiais de vidro não aparecem fielmente em snapshots. Valide contraste, transparência e interação também na janela real.

O aplicativo deve abrir pelo LaunchServices (`open`). Execução direta do binário já deixou o processo ativo sem janela.

## 10. Evidência versus pendência

### Registrado antes desta revisão, sem nova execução aqui

- Builds Debug/Release concluídos e checks existentes aprovados no registro anterior.
- Capturas de biblioteca, split, busca, leitura, transparência e estilos.
- Teste local do menu de senhas.
- Teste de entrega de URL HTTP pelo LaunchServices com sessão temporária.
- Medição anterior de um redimensionamento de página ao abrir biblioteca após otimização.

Esses registros ajudam a orientar investigação, mas não são uma validação nova de todo o workspace atual.

### Ainda precisa de validação específica

- Runtime macOS 26 real.
- Tradução e resumo em execução real.
- Notificações e geolocalização com permissões concedidas e negadas.
- Impressão, PDF, capturas e arquivo web com páginas variadas.
- Pausa/retomada de downloads e comportamento após falha.
- Importações com cópias reais de perfis e exportação/importação de Space.
- Isolamento e limpeza de janelas privadas no ciclo completo.
- Drag/drop, swipe, foco, contraste e materiais em uso manual.
- Distribuição assinada/notarizada, caso se torne objetivo.

### Verificado nesta revisão documental

Inspeção do código, scripts, configurações Xcode, status Git, ambiente instalado e documentação anterior. Nenhum build nem teste funcional do navegador foi executado: não houve mudança no código do aplicativo. As verificações finais abrangem links locais, JSON do workspace, regras de ignore, preservação das imagens e whitespace do diff.

## 11. Ordem sugerida para continuar

1. Escolher um fluxo pendente concreto conforme o próximo pedido; não adicionar outra grande leva de recursos antes de validar os existentes.
2. Se o objetivo for distribuir, corrigir primeiro o empacotamento que pode usar build antigo.
3. Se o objetivo for uso diário, testar sessão, isolamento entre Spaces, downloads e navegação privada.
4. Se houver falha visual, reproduzir com fixture e conferir também a janela real.
5. Retomar integração de credenciais como tarefa separada, preservando a distinção entre cofre próprio e serviços Apple.
6. Medir memória incluindo processos WebKit; preservar carregamento lazy e exclusões de mídia/chamadas no descarregamento.
7. Commitar apenas mudanças revisadas da tarefa; nunca incluir automaticamente todo o workspace.

## 12. Convenções para próximas alterações

- Comunicação e documentação geral em português; código, identificadores e comentários técnicos seguem o padrão existente em inglês.
- Reutilizar helpers e APIs nativas antes de criar novas abstrações ou dependências.
- Corrigir causa compartilhada e conferir todos os chamadores.
- Preservar identidade visual nativa, sidebar com endereço e materiais legíveis.
- Manter suporte a redução de movimento e transparência.
- Não alterar dados reais para demonstrar um recurso.
- Não declarar teste passado sem executá-lo ou identificar que se trata de registro histórico.
- Licenças de terceiros acompanham os respectivos recursos; não inventar licença geral do projeto.

Ao terminar uma tarefa, registrar aqui: arquivos alterados, comportamento entregue, comando executado e resultado, pendências e próximo passo. Remover informações superadas do estado atual, preservando evidências relevantes em documentação específica.

## Atualizações de 2026-10-14

- Miniplayer: capa, título/artista, transporte sempre visível e centralizado, Liquid Glass nativo com fallback para reduzir transparência. Snapshot de revisão: `build/player-preview/player.png` (cacheDisplay não reproduz toda a composição do vidro).
- Assinatura Debug/Release: removido override ad hoc, usando Apple Development da equipe 85LQ36598Q. Nenhuma chave ou ACL existente foi apagada/afrouxada. Migração pode pedir autorização inicial; repetição em sessões reais ainda precisa ser observada.
- Teams: recuperação restrita a `/v2/unsupported-browser` nos hosts oficiais, inclusive restauração. Nova navegação recebe no máximo uma recuperação por aba; links de reunião e autenticação permanecem intactos. Login real não foi validado.
- Ajustes do site > personalização > Partes opacas: exceções por seletor ao tema/varredura automática, persistidas por host. Reaplicar transparência ao mesmo elemento remove a exceção e restaura seu estilo inline original.
- Verificações: `check-address.sh`, `check-secure-storage.sh`, `check-transparency.sh` (WebKit real, persistência e reversão), builds Debug/Release e verificação codesign.
- `make-dmg.sh` agora falha se a build falhar, evitando empacotar executável antigo. Artefato atualizado: `dist/Eclipse-1.0.dmg`. Aplicativo em `/Applications` não foi substituído.

## Separador com Limpar tudo — 2026-10-14

- `SpaceTabs` revela ação discreta com vassoura ao passar o mouse no separador. Foco de teclado e VoiceOver também revelam a ação.
- Ao clicar, abas comuns deslizam 48 pontos para a direita e desaparecem em 240 ms. Reduzir movimento usa somente fade de 120 ms.
- `closeUnpinnedTabs(in:matching:)` reutiliza `close(_:)` para descarregar páginas, limpar split/PiP e manter reabertura por ⌘⇧T. Atua somente nas abas capturadas no espaço original; novas abas, abas fixadas ou movidas durante a animação são preservadas.
- Check executado: `bash scripts/check-sweep.sh`, com sessão descartável, cobrindo abas, pins, essenciais, pastas, outro espaço, split, descarregamento e reabertura.
- Screenshot do usuário confirma o prompt do item `Eclipse Safe Storage`; a escolha “Permitir Sempre” deve ser feita pelo usuário na build assinada. Não alteramos nem removemos a chave existente.

## Ajuste compacto do miniplayer — 2026-10-14

- Estado recolhido com capa de 32 pt, título/artista e 10 pt de padding (52 pt de altura).
- Hover ou foco de teclado expande progresso/transporte; VoiceOver mantém controles acessíveis. Mola sem bounce de 300 ms, interrompível. Reduzir movimento troca o estado sem animar dimensões.
- Controles permanecem montados no tamanho final e são revelados por recorte, evitando deformação durante a expansão.
- Vassoura de Limpar tudo menor, com traço de 1 pt e contorno sem detalhe interno.

## Modo dev (F12) e barra superior — 2026-10-14

- Menu **Develop**: F12 / ⌥⌘I alternam o Web Inspector nativo do WebKit (`DeveloperTools.swift`, API privada `_inspector` checada em runtime, com alerta de fallback). Console, seleção de elemento, fontes/depurador e recarregar sem cache.
- Itens do menu habilitam por `isLoaded` (observado) ou inspetor destacado aberto; `webView` não é observado e deixava F12 desabilitado em aba nova.
- `check-developer-tools.sh`: o check força `menuNeedsUpdate` antes do F12 sintético (SwiftUI só atualiza estado do menu ao abri-lo). Resultado: PASS.
- Barra superior conforme referência do usuário: botões redondos 34 pt (ícone 14 pt), 6 pt entre eles, linha centrada nos semáforos sem sobra embaixo, 8 pt até a barra de endereço. Barra de endereço com altura igual aos botões, cantos em cápsula, 14/8 pt de padding.
- Checks: build Debug, `check-developer-tools.sh`, `check-motion.sh`, `check-sweep.sh` — todos PASS. Snapshot não renderiza Liquid Glass; conferir na janela real. DMG não regenerado.
- Visual do inspetor: acoplado vira cartão arredondado (12 pt, contínuo) com sombra leve, 6 pt das bordas do painel e sobrepondo 6 pt da página (`PageHost` em `DeveloperTools.swift`). Mantém a altura/largura que o WebKit define no eixo de acoplamento, senão o tamanho salvo encolheria a cada relayout. Janela separada: fundo fosco (`NSVisualEffectView`) com o mesmo cartão a 8 pt das bordas. O conteúdo interno do inspetor continua o da Apple.
- Ajuda visual: `BROWSER_INSPECTOR_PREVIEW=docked|window` com `BROWSER_SESSION` abre example.com com o inspetor e mantém o app aberto.

## Versão 2.0 — 2026-10-14

- `MARKETING_VERSION` 2.0, build 2 (Debug e Release do target Browser). `make-dmg.sh` gerou `dist/Eclipse-2.0.dmg`, checksum válido, assinatura verificada. `/Applications` não substituído.
- Barra superior: com Avançar visível a linha excedia a sidebar e deslocava toda a coluna. `TopBar` usa `ViewThatFits`: botões 34 pt → 28 pt → sem o botão da sidebar (fica no menu). Conferido em 268/236/200 pt com captura real. DMG 2.0 regerado.

## Desempenho: Speedometer 3.1 — 2026-10-14

- Usuário mediu 25,1 no Eclipse (M2). `scripts/check-speedometer.sh` (build Debug com `-O`, sessão descartável, `BROWSER_SPEEDOMETER`) mede o app; extensões entram copiando `extensions.json` + `Extensions/` para a pasta da sessão.
- Resultados na mesma máquina (ruído alto, ±4): WKWebView puro 41,6 / 34,3 / 36,0; Eclipse sem extensões 36,4 / 37,5; sem bloqueador de rastreadores 38,3; só uBlock Origin Lite 37,0; só Senhas do iCloud 25,7; ambas 26,0.
- Causa: extensão Senhas do iCloud injeta `content_script.js` de ~850 KB em todos os quadros (`all_frames`) e não funciona aqui (depende de native messaging, não suportado). O Eclipse sem ela empata com WKWebView puro.
- Aviso adicionado na lista de extensões (`ExtensionManager.needsNativeApp`). Não desativamos a extensão do usuário automaticamente.

## Versão 4.0 (build 6, inclui correções planejadas como 3.1.1) — 2026-10-14

- **Seleção de texto no topo da página**: `.windowBackgroundDragBehavior(.enabled)` fazia cliques na página sob a barra de título transparente arrastarem a janela e o duplo clique dar zoom. Removido das duas cenas; as margens em volta da página continuam arrastando via `WindowDragGesture` em `BrowserWindow`. Subclasse de `WKWebView` com `mouseDownCanMoveWindow = false` não resolvia.
- **⌘T**: `CommandMode.newTab` desfoca o painel (`NewTabOverlay`) e mostra o campo no centro; a aba só é criada no envio (aba em branco selecionada é reaproveitada). Esc ou clique fora cancela. `StartPage` virou um botão que abre o mesmo campo.
- **Sugestões**: o campo de nova aba mostra favoritos e sites mais visitados antes de digitar; ao digitar, abas abertas, histórico/favoritos e sugestões do buscador.
- Evidência: `scripts/check-titlebar.sh` (duplo clique sintético sob a barra de título + fluxo ⌘T). Com a janela inativa o macOS não entrega o clique à página e o check registra isso.

## Bloqueador nativo concluído + biblioteca empurrando a página — 2026-10-16

- Proteção (EasyList/EasyPrivacy, exceções, regras próprias, cosmético, atualizações) controlada só pela biblioteca → Proteção na sidebar expandida, popover do site e Ajustes > Privacidade. Escudo removido da `BottomBar`; `TrackerBlocker.protects` removido (sem uso). Detalhes em `docs/native-protection.md`.
- Biblioteca deixou de sobrepor a página com um retângulo opaco: o slot da sidebar assume a largura expandida e `sidebarFootprint` a acompanha. `PageContainer` congela a largura durante a mola; ao encolher, a página é ancorada pela borda esquerda (empurrada pela sidebar), ao crescer pela direita; reflow único ao assentar. Alvo sem arredondamento evita salto de 0,5 pt.
- `check-motion.sh` agora exige que abrir/fechar Configurações não gere larguras intermediárias (no máximo cauda sub-pixel) e que a página ganhe/devolva espaço.
- Pastas: `FolderIconPicker.symbols` de 63 para 147 símbolos SF, todos validados com `NSImage(systemSymbolName:)` no macOS 27.
- Checks: build Debug, `check-blocking.sh` PASS, `check-motion.sh` PASS 3×, snapshots da sidebar e de Proteção. Animação na janela real ainda deve ser conferida a olho (snapshot não mostra movimento).

## Adblock reforçado, pastas, vassoura e PiP de reuniões — 2026-10-16

- Terceira lista **uBlock Origin** (`Resources/blocking-ublock.json`, 19.558 regras: uAssets filters/privacy/badware/quick-fixes/unbreak + Peter Lowe), baixada em partes verificadas por SHA-256 e combinada (`BlockingFilter.parts`, `BlockingRules.combine`). `Settings.ublock` é opcional para decodificar ajustes antigos; cache antigo sem a lista usa a do bundle.
- `BlockingRules.builtin`: bloqueia endpoints de anúncio do Outlook (AdsAggregate, MessageAdList, outlookads) e do YouTube (pagead, stats/ads, ptracking, ad_break). url-filter do WebKit não aceita `|`.
- `Resources/blocking-scriptlets.js` (página, document start, todos os frames; só YouTube/Outlook): poda do agendamento de anúncios no YouTube, CSS cosmético, fallback que pula/acelera anúncio costurado e remove o aviso de bloqueador; CSS de anúncios do Outlook. Liberação via handler `eclipseShield` (lista uBlock ligada e site não liberado).
- Checks: `check-blocking.sh` PASS, incluindo `check-scriptlets.swift` (JavaScriptCore), atualização real (`BROWSER_BLOCKING_UPDATE_CHECK=1`) e vídeo real do YouTube (`BROWSER_BLOCKING_YOUTUBE_CHECK=1`). Anúncio do Outlook não foi testado com conta real.
- Pastas: ícone padrão em contorno 16 pt alinhado aos favicons, sem caixa de fundo; contador removido.
- Limpar tudo: novo desenho da vassoura, que balança (keyframes) ao clicar; abas saem em cascata de cima para baixo (atraso 35 ms, máximo 8 passos), com deslize, desfoque e fade; reduzir movimento faz só fade. `check-sweep.sh` PASS.
- PiP automático desativado para reuniões (`isMeetingSite`): trocar de aba não abre mais a mini-janela do Teams. Vídeos comuns seguem a preferência existente; o botão de PiP manual continua. `check-motion.sh` PASS.

## Painel Proteção, pastas abertas, X do miniplayer e sugestões — 2026-10-16

- `ProtectionPane` refeito no estilo Ajustes do Sistema: cabeçalho de status (escudo verde + interruptor geral + regras ativas), "Este site" com favicon e oferta de recarregar só depois de mudar, listas com ícones coloridos, atualização, sites permitidos (campo inline), Avançado (domínios, ocultar elemento, elementos ocultos). `PaneHeader` deixou de ser privado.
- Pastas abertas no topo: pasta e conteúdo ficam num cartão arredondado contínuo (`FolderGroupEdge`/`FolderGroupBackground`, desenhado atrás da linha porque `listRowBackground` ignora cantos no macOS).
- Miniplayer: X no canto ao passar o mouse; pausa e oculta até a aba tocar de novo (`NowPlaying.dismiss`, carência de 2 s). Sem check automatizado (precisa de áudio real).
- Campo de comando/nova aba: sugestões do Google via `client=chrome` (UTF-8, idioma do sistema, inclui um site sugerido com título), mantidas enquanto se digita; `CommandRanking` só aceita início de palavra no título ou no host (texto no caminho/consulta não conta). Ordem: site mais provável (host começa com o texto) → até 5 sugestões → até 2 abas → até 3 favoritos/histórico. `check-address.sh` cobre ranking e parsing.
- Checks executados: address, blocking, motion, sweep, language — PASS. Snapshots de Proteção e da pasta aberta conferidos.
