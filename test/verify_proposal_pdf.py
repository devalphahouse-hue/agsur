"""Checks the actual PDFs produced by proposal_pdf_test.dart, not source strings."""
from pathlib import Path
import re
import pdfplumber

expected = [
    'Certificado de Exportação e Aeronavegabilidade',
    'Curso de Familiarização AT',
    'Dzus em Aço Inoxidável em todos os Painéis',
    'Entradas de Ar - Gen I Filtro Redondo / Entrada de Ar XFlow',
    'Curso de Motores Pratt & Whitney no Brasil',
    'Painel de Instrumento Analógico / Painel MVP-50 Digital',
    'Tanque Grande STD',
    'Freio Elétrico da Bomba',
    'Sistema de Combustível para Translado',
    'Transição para Piloto nas Aeronaves Air Tractor',
]
for model in ['AT-402B-15AG', 'AT-402B-34AG']:
    path = Path('build/test-output') / f'{model}.pdf'
    with pdfplumber.open(path) as pdf:
        assert len(pdf.pages) == 3, (model, 'paginação alterada')
        pages = [re.sub(r'\s+', ' ', p.extract_text() or '') for p in pdf.pages]
        first = pages[0]
        compact = re.sub(r'\s+', '', first)
        assert 'PainelMVP|FaixaAzul|FiltroXflow' in compact, (model, 'configuração obrigatória ausente')
        for item in expected:
            assert re.sub(r'\s+', '', f'{item} (item de série)') in compact, (model, 'item ausente ou cortado', item)
        for number, page in enumerate(pdf.pages, 1):
            assert f'PAGE{number}/3' in re.sub(r'\s+', '', pages[number-1]), (model, 'rodapé ausente', number)
            for char in page.chars:
                assert char['x0'] >= -1 and char['x1'] <= page.width + 1 and char['top'] >= -1 and char['bottom'] <= page.height + 1, (model, 'texto fora da página', number)
        assert first.count('Incluso') == len(expected), (model, 'quantidade de itens inclusos')
        assert '1,340,280.00' in first, (model, 'preço base alterado')
        assert '1,440,115.00' in ' '.join(pages), (model, 'total negociado alterado')
        for value in ['23,500.00', '8,000.00', '4,460.00', '18,975.00', '16,000.00', '28,900.00']:
            assert value in first, (model, 'opcional alterado', value)
    print(f'{model}: 3 páginas, 10 itens de série inclusos e valores preservados.')
