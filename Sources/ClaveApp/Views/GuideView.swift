import ClaveLanguage
import SwiftUI

/// O guia de uso, em seções curtas.
struct GuideView: View {
    private static var sections: [(icon: String, title: String, lines: [String])] {
        [
            ("plus.circle", L("Adicionar músicas"), [
                L("Arraste arquivos ou pastas inteiras para a janela, ou use o botão + no alto."),
                L("Formatos aceitos: MP3, WAV, AIFF, M4A (incluindo Apple Lossless), FLAC e OGG. No OGG o Clave analisa e toca, mas não grava tags."),
                L("Cada faixa entra na fila e é analisada sozinha. Dá para continuar usando o app enquanto isso."),
                L("As músicas ficam onde estão. O Clave só altera um arquivo quando você manda gravar."),
            ]),
            ("tablecells", L("Ler a tabela"), [
                L("Tom: em que tom a música está, numa pastilha colorida. BPM: o andamento. Energia: de 1 (calma) a 10 (pista cheia)."),
                L("Clique no título de uma coluna para ordenar. Clique com o botão direito no cabeçalho para escolher as colunas."),
                L("Use Tom, BPM, Energia e Gênero, acima da tabela, para filtrar. Limpar tira todos os filtros."),
                L("Os cinco pontos da coluna Nota são a sua avaliação da faixa."),
            ]),
            ("circle.hexagongrid", L("Usar a roda de tons"), [
                L("Cada casa da roda é um tom. Por dentro ficam os menores (letra A) e por fora os maiores (letra B)."),
                L("Duas faixas combinam quando estão na mesma casa, em casas vizinhas com a mesma letra (8A com 7A ou 9A), ou na mesma casa trocando a letra (8A com 8B)."),
                L("Com uma faixa carregada, a roda acende o tom dela e os que combinam."),
                L("Clique numa casa para ver só as faixas daquele tom. Clique de novo para tirar o filtro."),
            ]),
            ("waveform", L("Ouvir e mexer nos cues"), [
                L("Dois cliques numa faixa carregam a faixa no painel de cima e começam a tocar. A barra de espaço toca e pausa."),
                L("Clique em qualquer ponto da onda para pular até lá."),
                L("As bandeiras são os cues: pontos onde a música muda (entrada da batida, pausa, volta). O app marca até 8."),
                L("+ cue marca um cue no ponto que está tocando. Snap cue traz o cue selecionado para esse ponto."),
                L("Arraste uma bandeira para mudar de lugar; ela gruda na batida mais próxima. Segure Option para soltar fora da batida. Botão direito apaga."),
                L("Embaixo da onda aparece a energia de cada trecho entre dois cues."),
            ]),
            ("pianokeys", L("Conferir o tom no piano"), [
                L("O botão Piano abre um teclado. As teclas marcadas são as notas do tom da faixa."),
                L("Toque por cima da música: se as notas marcadas soam bem, o tom está certo."),
            ]),
            ("square.split.2x1", L("Decks: ouvir duas faixas juntas"), [
                L("Na aba Decks, dois cliques numa faixa da tabela a põem no deck A. O Clave procura na coleção quem combina com ela e põe a primeira ideia no deck B."),
                L("As setas de Ideias trocam a parceira; o contador mostra qual você está ouvindo e quantas há (1 / 7)."),
                L("Testar mashup toca as duas juntas, com as batidas casadas. A barra de espaço faz o mesmo. Durante o teste, clicar num cue leva as duas faixas para aquele ponto; clicar na onda move só aquele deck, sem perder a batida."),
                L("Quando os tons não batem, o deck B mostra a troca proposta (5A → 12A, +1 semitom) e já toca transposto. O menu Tom de cada deck sobe ou desce o tom à mão."),
                L("BPM mestre é o andamento em que as duas tocam. Cada deck mostra o BPM da faixa e o BPM em que ela está tocando."),
                L("Loop repete um trecho de um deck, a partir da batida em que ele está, enquanto o outro segue. O crossfader vai de só A a só B; no meio, os dois inteiros."),
                L("O filtro ao lado das setas restringe as ideias a uma playlist, a uma faixa de BPM ou a uma faixa de energia."),
            ]),
            ("star", L("Mashups favoritos e sets"), [
                L("Salvar mashup guarda o par na lista Mashups favoritos, na barra lateral. Lá você dá nota de 1 a 5 e abre o par de volta com dois cliques."),
                L("Exportar faixas entrega o áudio das duas músicas para terminar o mashup num programa de produção: arraste, copie ou salve numa pasta. Os originais não mudam."),
                L("A opção Já no BPM e no tom do mashup grava cópias em WAV já ajustadas. O Clave não gera um arquivo único com a mistura."),
                L("Na chave DJ Mix, as ideias viram próximas faixas possíveis. Testar DJ mix toca o fim da faixa do deck A com o começo da faixa do deck B: passe de uma para a outra no crossfader."),
                L("Salvar na playlist põe as duas faixas numa playlist, na ordem, leva a faixa do deck B para o deck A e traz ideias para a seguinte. Repetindo, você monta o set faixa a faixa."),
                L("A lista Combinam com a faixa mostra, para a faixa carregada, as que encaixam em tom e energia."),
            ]),
            ("music.quarternote.3", L("Acordes"), [
                L("Embaixo da onda aparecem as trocas de acorde, pelo grau dentro do tom (i, VI, III, VII). Minúsculas são acordes menores."),
                L("Na tabela, Acordes mostra a volta que mais se repete na faixa e Troca diz de quanto em quanto tempo o acorde muda. Faixas com a mesma volta costumam se misturar bem."),
                L("Botão direito numa faixa → Exportar acordes em MIDI grava a progressão para abrir num programa de produção."),
                L("O Clave reconhece acordes maiores e menores; acordes mais complexos aparecem como o maior ou o menor mais parecido."),
            ]),
            ("folder", L("Organizar em playlists"), [
                L("O botão + ao lado de Playlists cria uma playlist ou uma pasta. Pastas guardam playlists e outras pastas."),
                L("Arraste faixas da tabela para uma playlist. Cada playlist pode ter um emoji."),
                L("Apagar uma playlist não apaga as músicas da coleção."),
            ]),
            ("square.and.pencil", L("Editar e gravar nos arquivos"), [
                L("O botão do canto de cima à direita abre os Dados da música. Com uma faixa selecionada você edita título, artista, álbum, gênero, comentário, tom, energia e BPM. Com várias, o que digitar vale para todas."),
                L("As edições ficam no Clave. Para irem para dentro do arquivo, use Gravar. Faixas com algo a gravar ganham um ponto laranja e aparecem em A gravar nos arquivos."),
                L("Por padrão o Clave escreve \u{201C}6A - Energy 6\u{201D} antes do comentário e preenche os campos de tom e de BPM, que o rekordbox e os outros programas de DJ leem. Nos Ajustes dá para mudar o que escrever e onde."),
                L("Toda gravação é feita numa cópia. O Clave confere que o áudio da cópia é idêntico ao do original e só então troca o arquivo. Se algo não bater, o arquivo fica como estava."),
                L("Limpar tags procura propaganda de site e numeração no título e mostra o antes e o depois para você escolher."),
                L("Capa com o tom, nos Ajustes, põe o código do tom por cima da capa para ler na tela do player. A capa original fica guardada no arquivo e volta quando você escolher Manter a capa original."),
            ]),
            ("arrow.up.forward.app", L("Levar cues e playlists para o rekordbox"), [
                L("O Clave não mexe no rekordbox. Ele gera um arquivo XML, e é você quem importa esse arquivo lá."),
                L("Primeiro, no rekordbox, exporte a sua coleção: Arquivo → Exportar coleção em formato xml. É por esse arquivo que o Clave sabe quais faixas já têm cues."),
                L("No Clave, use Arquivo → Exportar para o rekordbox, escolha o arquivo exportado e salve o XML novo."),
                L("Faixa que já tem cue no rekordbox fica de fora, a menos que você ligue Substituir os cues que já existem."),
                L("O XML leva os cues, o tom e as playlists do Clave. A grade de batidas e o BPM do rekordbox não são trocados; os cues do Clave são encaixados na grade dele."),
                L("Antes de importar, faça o backup da biblioteca pelo próprio rekordbox."),
            ]),
            ("questionmark.diamond", L("Serato e Traktor"), [
                L("Vêm desligados. Foram feitos pela descrição pública dos formatos e não puderam ser conferidos nos programas de verdade. Para usar, ligue em Ajustes e faça primeiro um teste com poucas faixas de que você tenha cópia."),
                L("Serato: Arquivo → Gravar cues para o Serato grava os cues dentro dos arquivos MP3 e AIFF. Criar crates do Serato cria um crate por playlist do Clave."),
                L("Traktor: Arquivo → Levar cues e playlists para o Traktor altera o collection.nml que você escolher, depois de fazer uma cópia de segurança ao lado dele. Faça isso com o Traktor fechado."),
                L("Nos dois, faixa que já tem cue fica de fora. No Serato isso inclui toda música que ele já analisou: na prática, serve para músicas que ainda não passaram por lá."),
            ]),
            ("square.stack.3d.up", L("Stems: voz, melodia, baixo e bateria"), [
                L("Quando uma faixa entra num deck, o Clave a separa em quatro partes. Leva cerca de meio minuto; o deck já toca enquanto isso, e os controles aparecem quando termina."),
                L("Cada parte tem um controle de nível. Clicar no nome da parte tira ou devolve a parte à mistura. Com as quatro no máximo, o que toca é a faixa original, sem nenhuma perda."),
                L("O menu Stems do deck traz atalhos (Só a voz, Sem a voz, Só a bateria, Sem a bateria) e a exportação: Exportar parte grava a parte em WAV para arrastar, copiar ou salvar numa pasta."),
                L("Nada fica guardado: os stems calculados vivem numa pasta temporária (até 2 GB; os mais antigos saem quando enche), e as partes exportadas ficam lá também. Tudo some quando o Clave fecha. Nos Ajustes dá para desligar a separação automática."),
                L("A separação é feita por um modelo de inteligência artificial e não é perfeita: pode sobrar um resto de uma parte na outra. O modelo é o SCNet, de licença MIT."),
            ]),
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(L("Como usar o Clave"))
                    .font(.largeTitle.weight(.bold))
                ForEach(Self.sections, id: \.title) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(section.title, systemImage: section.icon)
                            .font(.title3.weight(.semibold))
                        ForEach(section.lines, id: \.self) { line in
                            Text(line)
                                .fixedSize(horizontal: false, vertical: true)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color.brandBackground)
    }
}
