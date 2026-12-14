import 'package:flutter/material.dart';

Future<bool> confirmSharedClientAccess(
        BuildContext context, String email) async =>
    await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
                  scrollable: true,
              title: const Text('Reutilizar acesso do cliente'),
              content: Text(
                  'O e-mail $email já possui acesso. O novo contrato manterá os dados deste lead e ficará disponível na mesma conta, junto com os contratos anteriores. Deseja continuar?'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Voltar')),
                TextButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Reutilizar acesso'))
              ],
            )) ??
    false;
