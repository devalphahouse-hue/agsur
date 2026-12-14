import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '/backend/financing.dart';
import '/core_ui/core_ui.dart';

class ProposalFinancingFields extends StatefulWidget {
  const ProposalFinancingFields(
      {super.key,
      required this.creditDate,
      required this.term,
      required this.entryController,
      required this.onDate,
      required this.onTerm});
  final DateTime? creditDate;
  final String? term;
  final TextEditingController entryController;
  final ValueChanged<DateTime> onDate;
  final ValueChanged<String?> onTerm;
  @override
  State<ProposalFinancingFields> createState() =>
      _ProposalFinancingFieldsState();
}

class _ProposalFinancingFieldsState extends State<ProposalFinancingFields> {
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(16),
      child: AppCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Dados de financiamento',
            style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        OutlinedButton.icon(
            onPressed: () async {
              final d = await showDatePicker(
                  context: context,
                  initialDate: widget.creditDate ?? DateTime.now(),
                  firstDate: DateTime(2020),
                  lastDate: DateTime(2100));
              if (d != null) widget.onDate(d);
            },
            icon: const Icon(Icons.calendar_month),
            label: Text(widget.creditDate == null
                ? 'Selecionar início do financiamento'
                : DateFormat('dd/MM/yyyy').format(widget.creditDate!))),
        const Text(
            'Ao escolher uma aeronave do estoque, a previsão de entrega preenche esta data. Você pode conferir e ajustar antes de salvar.',
            style: TextStyle(color: Colors.white70, fontSize: 12)),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
            value: ['5', '7'].contains(widget.term) ? widget.term : null,
            isExpanded: true,
            decoration: const InputDecoration(
                labelText: 'Prazo de financiamento *',
                border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: '5', child: Text('5 anos')),
              DropdownMenuItem(value: '7', child: Text('7 anos'))
            ],
            onChanged: widget.onTerm),
        const SizedBox(height: 16),
        const Text('Sinal fixo de 5%', style: TextStyle(color: Colors.white70)),
        const SizedBox(height: 12),
        AppFormField(
            controller: widget.entryController,
            label: 'Entrada total incluindo o sinal',
            placeholder: '15%',
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setState(() {})),
        const SizedBox(height: 12),
        ValueListenableBuilder<TextEditingValue>(
            valueListenable: widget.entryController,
            builder: (_, v, __) {
              final entry = parsePercentToFraction(v.text);
              return Text(
                  isValidProposalEntry(entry)
                      ? 'Entrada total: ${proposalEntryLabel(entry!)}. O sinal já está incluído.'
                      : 'Informe uma entrada total entre 5% e 100%.',
                  style: TextStyle(
                      color: isValidProposalEntry(entry)
                          ? Colors.white70
                          : Colors.amber));
            }),
        const SizedBox(height: 16),
        const Text(
            'Ao cadastrar, o sistema salva a proposta e abre o PDF automaticamente. O documento também pode ser gerado novamente nos detalhes.',
            style: TextStyle(color: Colors.white70, fontSize: 12)),
      ])));
}
