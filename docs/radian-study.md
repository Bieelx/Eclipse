# Referência Radian para o Eclipse

Estudo local em 10/12/2026. Aplicativo: `/Applications/Radian.app`, versão do bundle 27.5.5, build 46; a tela Sobre mostra “27.5 (Update 5)” e RadianKit 158.

## Evidência e limites

Inspeção visual e árvore de acessibilidade das nove categorias principais: Window, Tabs, Search, Links, Websites, Privacy, Extensions, Shortcuts e About. Inventário dos menus Radian, File, Edit, View, History, Tabs, Spaces, Extensions, Window e Help. A edição do endereço foi observada com ⌘L em uma página YouTube já aberta. Capturas e inventários ficam em `.local/radian-study/`, fora do Git, pois incluem o desktop e nomes das abas existentes.

O bundle inclui RadianKit.framework, helpers de renderização/GPU e recursos `uBlock0.chromium`. O executável liga RadianKit, AppKit, MetalKit e WebKit. Isso estabelece presença desses componentes; não estabelece que uma página específica combine motores. Não houve decompilação, extração de implementação ou acesso aos dados de login do Radian.

## Padrões observados

| Área | Radian observado | Adaptação no Eclipse |
| --- | --- | --- |
| Ajustes | Janela própria, categorias agrupadas, título compacto, ícones coloridos | Janela via ⌘,; grupos Navegador, Navegação na web e Seus dados; mantém formulários compartilhados com a biblioteca |
| Organização | Window, Tabs e Search separados | Aparência, Abas e Pesquisa separados; preferências existentes mantêm as mesmas chaves |
| Exemplos | Miniaturas de layout em Window; campo de pesquisa ilustrado em Search | Miniaturas nativas de materiais e campo de pesquisa ilustrado; sem copiar imagens do Radian |
| Busca | Endereço compacto com superfície fosca; sugestões junto ao campo | Material regular, borda sutil e sombra apenas no campo flutuante; ranking e atalhos preservados |
| Controles | Sidebar, voltar e recarregar circulares; configurações do site junto ao endereço | Reutiliza controles circulares e configurações do site existentes |
| Sidebar | Superfície translúcida escura, aba ativa em placa discreta | Material AppKit de sidebar com desfoque atrás da janela; tinta por Space, curvas calibradas e miniaturas responsivas |
| Viewport | YouTube ocupa a área disponível junto à sidebar | Remove congelamento de largura no PageContainer; conteúdo segue os bounds reais durante arraste e animação |

Window mostra opções “Simple” e “Compact”, além de “Concentric Windows” e “Window Bezel”. “Customize Toolbar” e “Translucency” aparecem com “Soon”; não foram tratados como recursos funcionais para reproduzir. Search contém escolha de buscador, sugestões e atalhos. Websites agrupa permissões por tipo; Privacy separa rastreamento, cookies, anúncios e histórico. Links reúne navegador padrão, prévia de links e abertura em segundo plano. Shortcuts organiza atalhos por tarefa.

## Decisões

Manter SwiftUI/AppKit/WebKit e reaproveitar os formulários existentes reduz mudança de comportamento e preserva recursos próprios. Uma mudança de motor seria outro projeto e não é necessária para reorganizar ajustes ou corrigir dimensões da página.

O congelamento anterior recortava a página e só aplicava sua largura final ao fim da animação. A nova solicitação prioriza redimensionamento contínuo. O container agora atualiza somente os hosts visíveis; chamadas em segundo plano preservam seu viewport. Mantém a mesma WKWebView, sem screenshot, escala do conteúdo ou recarga da página.

O check de movimento exige larguras intermediárias, dimensões finais corretas e ajuste ao container. Também verifica viewport WebKit, PiP e transições interrompidas. Eventos DOM de resize só são exigidos quando a janela fica visível durante a amostragem e Reduzir Movimento está desligado: WebKit pode adiá-los em janelas ocluídas ou em outro Space; o relatório indica quando essa parte foi pulada. Isso não mede FPS do YouTube e não prova equivalência de renderização entre Chromium e WebKit. Validação de suavidade em sites pesados depende do conteúdo e do hardware.

## Validação desta entrega

- `scripts/build.sh`: Debug arm64 e x86_64 compilado.
- `scripts/check-motion.sh`: PASS; dimensões intermediárias e finais, resize DOM, PiP, transições interrompidas, minimizar e tela cheia.
- `scripts/check-interaction.sh`: PASS; busca com 20.000 entradas, ranking, cancelamento e atualização do índice.
- `scripts/check-link-preview.sh`: PASS; cliques, arraste, links externos, ⌘clique e expansão na mesma janela.
- `scripts/check-language.sh`: PASS; traduções empacotadas e interpolação.
- Janela central aberta pelo comando real do menu e inspecionada em `build/radian-settings-window.png`. Captura reproduzível: `BROWSER_SETTINGS=window:appearance bash scripts/snapshot.sh build/radian-settings-window.png scripts/fixtures/ui-session.json 4`.

Não foi produzida uma migração de todos os recursos do Radian. O estudo cobre suas categorias e menus principais; o trabalho aplica os padrões de ajustes, busca e layout priorizados pelo pedido. Subfluxos com contas, sincronização e extensões próprias não foram exercitados.

## Refinamento da sidebar — 10/12/2026

O segundo pedido priorizou cor, translucidez, fosco do conteúdo atrás e curvas do Radian. Uma captura nativa de janela, sem sombra e em 2×, foi usada para comparar as silhuetas. O resultado é uma aproximação visual medida; não é uma extração dos parâmetros internos do Radian.

- `SidebarBackdrop` usa `NSVisualEffectView`, material `.sidebar` e composição `.behindWindow`; o fosco amostra desktop e outras janelas. A janela é não opaca e tem fundo transparente. O AppKit mantém a resposta a foco e à preferência Reduzir Transparência.
- O modo Vidro fosco usa `.windowBackground`. A sidebar flutuante e as miniaturas usam `.withinWindow`, pois precisam amostrar o conteúdo dentro da própria janela.
- A cor do Space continua como uma tinta por cima do material, com força recalibrada e limite 0…1. As preferências gravadas de material, tonalidade e arredondamento são preservadas.
- Curvas contínuas nominais: janela 28 pt, página 34 pt, linhas 12 pt, endereço 18 pt e campo flutuante 24 pt. O contorno efetivo das curvas contínuas excede o raio nominal; foi calibrado pelas extensões observadas de aproximadamente 32/40 pt. O slider de arredondamento continua multiplicando os raios.
- Borda discreta de 0,5 pt separa a página do material. O recorte vem antes de `ignoresSafeArea`, preservando endereço e controles sob a barra de título.
- Um crash anterior, exposto por temas automáticos ativos em uma página sem domínio, foi corrigido em `SiteThemes.files(for:)`: índices sem o último substituem o intervalo que ficava negativo com zero rótulos. O check de movimento cobre a página sem domínio.

A tonalidade final depende do conteúdo atrás, do foco, da aparência do sistema e das preferências de acessibilidade. Capturas via `cacheDisplay` não reproduzem integralmente o material do compositor; a comparação visual usa `screencapture -l` da janela real. Capturas de referência permanecem em `.local/radian-study/`.

Verificação do refinamento: build Debug, material nativo e geometria em `check-motion.sh`, e fluxo de título/⌘T em `check-titlebar.sh`. Em execuções com janelas ocluídas/em outro Space, o relatório do movimento registra a dispensa dos eventos DOM de resize; o de título registra quando a entrega de clique ao conteúdo não foi verificada sem foco. A última execução do movimento também confirmou eventos DOM de resize com a página visível. As dimensões nativas, o viewport final, os controles da janela e a criação de aba no envio continuam verificados. O script `check-transparency.sh` passou a usar `python3` do PATH, substituindo um caminho Homebrew ausente neste Mac.

`check-transparency.sh`: PASS após corrigir o interpretador e ampliar a janela de inicialização de 6 para 12 segundos (configurável por `BROWSER_TRANSPARENCY_DELAY`). A captura anterior mostrava documento ainda vazio antes da avaliação JavaScript. O check confirmou transparência automática, exceção opaca, persistência ao relançar e reversão da exceção. O material também acompanha explicitamente o modo claro/escuro do Space e a aparência de alto contraste.

Prévia final da janela pelo compositor: `build/sidebar-frost-small.png`. Referência e prévia usam conteúdo de fundo diferente; a cor do material não é uma constante RGB. O raio externo foi conferido novamente no bitmap em 2× após o ajuste das curvas.
