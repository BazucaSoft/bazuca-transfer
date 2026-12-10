# Pólvora · Sistema de design da Bazuca Soft (v1.0)

Este ficheiro é para o Claude Code (e para quem programa as apps). Lê-o inteiro antes de mexer na interface de qualquer app da Bazuca Soft. O canvas "Bazuca Soft · Design System Pólvora" mostra tudo desenhado; este documento diz como implementar.

## Ficheiros

| Ficheiro | Para quê |
|---|---|
| `tokens.json` | Fonte única de verdade: cores (escuro/claro), tipografia, espaçamento, raios, tamanhos, movimento, etiquetas, paletas ANSI. |
| `BazucaTokens.swift` | Tokens gerados para SwiftUI (`BZ.Space`, `BZ.Radius`, `BZ.Size`, `BZ.Font`, `BZ.Label`, `@Environment(\.bz)`). |
| `bazuca.css` | Tokens + componentes `.bz-*` para apps feitas com tecnologia web (Tauri, Electron, WKWebView). |
| `DESIGN-SYSTEM.md` | Este documento: regras e mapeamento de componentes. |

Copiar a pasta inteira para cada repositório em `Design/Polvora/` (ou num pacote Swift partilhado `BazucaDesign`). Nunca copiar valores soltos para dentro do código de uma app.

## Regras absolutas

1. **Nada de valores soltos.** Cor, tamanho de letra, espaçamento, raio e altura vêm sempre de um token. Se falta um token, propõe-se um novo em `tokens.json`; não se inventa no componente.
2. **Semáforos à esquerda**, a 20 px da margem, centrados verticalmente na toolbar de 52 px. Reservar 92 px à esquerda da toolbar. Em SwiftUI usar a janela nativa (`.windowStyle(.automatic)` + `.toolbar`), não desenhar semáforos falsos.
3. **Liquid Glass só na camada de navegação**: toolbar, sidebar, menus, popovers, toasts e HUDs. Conteúdo (tabelas, terminal, formulários) fica em superfícies sólidas (`bgContent`, `surface1`).
   - SwiftUI macOS 26: `.glassEffect()` / `GlassEffectContainer`; toolbars e sidebars nativas já trazem vidro.
   - AppKit: `NSGlassEffectView` (macOS 26) com recurso a `NSVisualEffectView` (`.sidebar`, `.menu`, `.hudWindow`) em versões anteriores.
   - Web: classe `.bz-glass` (blur 28 px, saturação 180 %, realce interior de 1 px).
4. **Âmbar com intenção.** `accent` só em: botão principal (um por vista), seleção, anel de foco, switch ligado, progresso, realce de menu. Texto âmbar usa `accentText`. Por cima do âmbar o texto é sempre `onAccent` (#221400), nunca branco.
5. **Escuro e claro.** Os componentes só leem tokens semânticos. Seguir o aspeto do sistema por omissão, com opção Escuro / Claro / Automático nas definições.
6. **Leitura.** Corpo 13 px, mínimo absoluto 11 px. Contraste mínimo 4,5:1 (já garantido pelos tokens; `text3` não se usa sobre `surface3`). Alvo clicável mínimo 24 px; controlo padrão 30 px.
7. **Tudo pelo teclado.** Foco visível com `focusRing` (3 px). Atalhos padrão do macOS (⌘N, ⌘W, ⌘,, ⌘F, ⌃⌘S para a sidebar, Esc fecha sheets, Enter ativa o botão principal).
8. **Estado nunca só por cor.** Sempre cor + ícone ou ponto + palavra.
9. **Português europeu, frases em minúsculas** ("Novo servidor"). Botões com verbo ("Ligar", "Guardar e ligar"); nunca "OK" quando há uma ação concreta.
10. **Simplificar sem amputar.** Funções avançadas vão para "Mostrar opções avançadas", menus de contexto ou painéis; nunca se removem.

## Tipografia

| Token | Tam./linha | Peso | Família | Uso |
|---|---|---|---|---|
| display | 30/36 | 700 | Bricolage Grotesque | Onboarding, estados vazios, Acerca de |
| title1 | 22/28 | 650 | Sistema | Título de painel de definições |
| title2 | 17/22 | 600 | Sistema | Cabeçalho de sheet, alerta, popover |
| title3 | 15/20 | 600 | Sistema | Grupo dentro de painel, cartão |
| headline | 13/18 | 600 | Sistema | Nome em linha de lista, título de toolbar |
| body | 13/18 | 400 | Sistema | Padrão: células, campos, menus |
| callout | 12/16 | 400–500 | Sistema | Rótulos de campo, cabeçalhos de tabela |
| caption | 11/14 | 500 | Sistema | Barra de estado, metadados, badges |
| section | 11/14 | 600, maiúsculas +5 % | Sistema | Secções da sidebar (única maiúscula permitida) |
| mono | 12/18 | 400 | JetBrains Mono / SF Mono | Caminhos, hosts, permissões |
| terminal | 13/20 | 400 | JetBrains Mono | Ecrã do terminal (utilizador ajusta 11–20) |

Pixel (Silkscreen) só como assinatura: versão no "Acerca de", etiquetas de easter egg, estados vazios. Números sempre com algarismos tabulares (`.monospacedDigit()` / `.bz-num`). Caminhos cortam no meio (`.truncationMode(.middle)`).

## Espaço e forma

- Espaçamento base 4: 2, 4, 8, 12, 16, 20, 24, 32, 40, 48, 64.
- Margem de conteúdo 16–20; padding de cartão 16; entre grupos de campos 24; entre secções 32.
- Raios: xs 4 (checkbox, kbd) · sm 6 (botão pequeno, badge, linha) · md 8 (botão, campo, item de sidebar) · lg 12 (cartão, menu) · xl 16 (popover, toast) · 2xl 20 (sheet, alerta, janela) · pill (pesquisa, switch).
- Regra concêntrica: raio interior = raio exterior − padding.
- Medidas fixas: toolbar 52, separadores 36, barra de estado 26, sidebar 232 (200–320), linha 30 (compacta 26, confortável 38, duas linhas 48), janela mínima 720 × 480, sheet 480–560 de largura.

## Componentes: mapeamento

| Componente | SwiftUI / AppKit | Web (`bazuca.css`) | Notas |
|---|---|---|---|
| Botão principal | `Button` + `.buttonStyle(BZButtonStyle(.primary))` | `.bz-btn.bz-btn--primary` | Um por vista. Fundo `accent`, texto `onAccent`, 600. |
| Botão secundário | `BZButtonStyle(.secondary)` | `.bz-btn` | `surface2` + `borderStrong`. |
| Botão fantasma | `BZButtonStyle(.ghost)` / `.borderless` | `.bz-btn--ghost` | Toolbars e ações em linhas. |
| Destrutivo | `BZButtonStyle(.danger)`; em alertas `.destructive` | `.bz-btn--danger`, `.bz-btn--danger-solid` | Suave por omissão; sólido (#D63A37 + branco) só a confirmar. |
| Tamanhos | `.controlSize(.small/.regular/.large)` → 24/30/38 | `--sm`, padrão, `--lg` | Só-ícone: quadrado, com `help()` / tooltip e `accessibilityLabel`. |
| Campo | `TextField` com `BZFieldStyle` | `.bz-input` (+ `--mono`) | 30 px, raio 8, foco = borda âmbar + anel 3 px. Erro: borda `danger` + texto de ajuda. |
| Pesquisa | `.searchable` ou `BZSearchField` | `.bz-input.bz-search` | Pílula, fundo `fillHover`. |
| Grupo de definições | `Form { }.formStyle(.grouped)` | `.bz-form-group` + `.bz-form-row` | Rótulo à esquerda (120 px), linhas de 38. |
| Checkbox / rádio | `Toggle(.checkbox)`, `Picker(.radioGroup)` | `.bz-check`, `.bz-radio` | 16 px, ligado = âmbar com marca `onAccent`. |
| Switch | `Toggle(.switch)` | `.bz-switch` | 34 × 20, ligado = âmbar. |
| Segmentado | `Picker(.segmented)` | `.bz-segmented` | Para trocar vista/filtro; selecionado = superfície elevada, não âmbar. |
| Slider / stepper | `Slider`, `Stepper` | `.bz-slider`, `.bz-stepper` | Trilho `fillTrack`, preenchimento `accent`. |
| Toolbar | `.toolbar` nativa (vidro automático) | `.bz-toolbar.bz-glass` | Ordem: semáforos → sidebar → navegação → título/subtítulo → espaço → vista e filtro → ação principal. Máx. 7 controlos. |
| Separadores | `TabView` estilo documento / janela com tabs nativas | `.bz-tabbar` + `.bz-tab` | 28 px dentro de barra de 36. Estado: ponto de etiqueta, spinner, ponto verde. |
| Sidebar | `NavigationSplitView` + `List(.sidebar)` | `.bz-sidebar` + `.bz-sidebar-item` | Itens 30, ativo = `accentSoft` + ícone `accentText`. |
| Caminho | `BZPathBar` (breadcrumbs) | `.bz-path` | Último segmento a 600. |
| Barra de estado | `HStack` de 26 px no fundo | `.bz-statusbar` | caption, `text2`. |
| Tabela | `Table` com `.tableStyle(.inset)` | `.bz-table` | Linhas 30, sem riscas, seleção `selection` com raio 6; sem foco `selectionInactive`. Números à direita. |
| Lista de duas linhas | `List` + `BZListRow` | `.bz-list-row` | 48 px: avatar 28, nome headline, detalhe mono 11. |
| Badge | `BZBadge(.success)` | `.bz-badge--*` | Ponto + palavra. `--mono` para protocolos. |
| Progresso | `ProgressView(.linear).tint(accent)` | `.bz-progress` | Âmbar a correr, verde ao concluir. |
| Menu | `Menu` / `NSMenu` nativos | `.bz-menu.bz-glass` | Realce âmbar sólido com texto `onAccent`. Atalhos à direita em `text3`. |
| Dica | `.help("Novo servidor ⌘N")` | `.bz-tooltip` | Nome + atalho. |
| Sheet | `.sheet` | `.bz-sheet` | Raio 20; rodapé: destrutivo à esquerda, Cancelar + principal à direita. |
| Alerta | `.alert` / `.confirmationDialog` | `.bz-alert` | Só para irreversível. Título em pergunta, botões empilhados. |
| Toast | `BZToast` em overlay | `.bz-toast.bz-glass` | Canto inferior direito, 5 s (erros ficam). |
| Estado vazio | `ContentUnavailableView` personalizada | `.bz-empty` | Pixel art + display + uma frase + uma ação. |

Os estilos `BZButtonStyle`, `BZFieldStyle`, `BZBadge`, `BZListRow`, `BZPathBar` e `BZToast` ainda não existem: são os primeiros componentes a criar no pacote `BazucaDesign`, usando só `BazucaTokens.swift`.

## Terminal

Duas paletas ANSI em `tokens.json` → `terminal`: **Bazuca Noite** (escuro) e **Bazuca Dia** (claro). Cursor âmbar em bloco, seleção âmbar a 30 %. O prompt usa a etiqueta da sessão em chip âmbar e o caminho em chip `info` suave.

## Ícones

SF Symbols (peso regular, escala média) no Swift. Na web, traço de 1,75 px numa grelha de 24. 16 px em listas e toolbars, 14 px em botões pequenos e menus, 20 px em destaque. Pixel art só no ícone da app e em ilustrações.

## Movimento

fast 120 ms (hover, pressão) · base 200 ms (switch, segmentado, painéis) · slow 320 ms (sheet, toast, mudança de vista). Mola só em elementos que entram. Com "Reduzir movimento", trocar deslizes por fades de 120 ms.

## Lista de verificação antes de dar um ecrã por acabado

- [ ] Nenhum hex, tamanho de letra ou espaçamento escrito à mão fora dos tokens.
- [ ] Funciona e lê-se bem em escuro e claro (testar os dois).
- [ ] Semáforos à esquerda, toolbar de 52, vidro só na navegação.
- [ ] No máximo um botão âmbar visível.
- [ ] Nada abaixo de 11 px; tabelas a 13 px, linhas de 30.
- [ ] Todos os controlos alcançáveis com Tab, foco visível, atalhos padrão.
- [ ] Estados (a carregar, vazio, erro, sucesso) desenhados, cada um com texto.
- [ ] Textos em português europeu, frases em minúsculas, verbos nos botões.
- [ ] Nenhuma funcionalidade removida: o avançado está escondido, não apagado.

## Pedido-tipo para o Claude Code

> Lê `Design/Polvora/DESIGN-SYSTEM.md` e `tokens.json`. Migra o ecrã X para o sistema Pólvora: substitui todos os valores soltos por tokens, usa os componentes da tabela de mapeamento, mantém todas as funcionalidades, e verifica a lista de verificação nos dois temas. Se precisares de um token que não existe, para e propõe-o em vez de o inventar.
