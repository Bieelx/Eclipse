# Teams: plano de memória

## O que o código já faz

- Cada aba cria seu WKWebView apenas quando exibida (`BrowserTab.loadedWebView`).
- Abas em segundo plano saem da hierarquia da janela; mídia e captura mantêm a página anexada (`ContentPanel`, `WebViewHost`).
- A suspensão padrão ocorre após 30 minutos, com verificação a cada minuto. Pressão de memória antecipa esse prazo (`BrowserStore.startIdleUnloading`).
- A suspensão preserva aba selecionada, split view, PiP, reprodução e câmera/microfone.
- “Open Pages” mostra RAM residente por processo. Processos compartilhados aparecem identificados; GPU e rede ficam fora desse número.

## O que ainda não foi demonstrado

O relato de aproximadamente 1 GB não identifica a divisão entre JavaScript/DOM do Teams, renderização, processos compartilhados e custo do navegador. Não há comparação autenticada antes/depois nesta alteração. Não atribuir esse total ao Teams usando somente a soma de processos WebKit, nem prometer uma redução percentual.

## Experimento proposto

1. Usar uma única aba autenticada do Teams e registrar RAM em “Open Pages”, mais footprint dos processos no macOS.
2. Repetir a mesma sequência de chats por 10 minutos. Registrar inicial, pico e valor após 5 minutos sem interação.
3. Repetir com transparência do site desligada e extensões desativadas, uma variável por vez. Isso testa custos adicionais do Eclipse.
4. Comparar a mesma conta e sequência no Safari, usando o mesmo tipo de medição.
5. Testar segundo plano sem chamada, chamada com câmera/microfone desligados, compartilhamento de tela e PiP. Verificar mensagens e chamadas recebidas.

## Caminho de otimização

Primeiro eliminar custo adicional comprovado pelo experimento. Não injetar limites arbitrários em timers, WebSockets ou mídia do Teams: isso pode quebrar chamadas e notificações.

Se o principal custo persistir na página inativa, considerar prazo de suspensão por site, opcional. Reutilizar o descarregamento existente. Explicar que suspender destrói a página, exige recarga ao voltar e interrompe seus eventos enquanto suspensa. Isso economiza memória em segundo plano; não reduz o custo de usar o Teams aberto em primeiro plano.

Antes de ampliar a suspensão, revalidar seleção, split, PiP e captura depois de qualquer `await` no descarregamento. Uma mudança de aba durante a consulta de mídia não pode descarregar a nova aba ativa. Chamadas silenciosas também precisam de validação real; ausência de captura não prova ausência de chamada.

A Microsoft descreve ganhos de arquitetura do Teams, mas os números publicados não são uma previsão para este host WKWebView: https://techcommunity.microsoft.com/blog/microsoftteamsblog/microsoft-teams-advantages-of-the-new-architecture/3775704
