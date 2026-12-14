import 'package:flutter/material.dart';
import '/backend/supabase/supabase.dart';
import '/security/access_control.dart';
import '/security/credentials_email.dart';
import '/core_ui/core_ui.dart';

class ClientAccessActions extends StatefulWidget {
  const ClientAccessActions({super.key, this.leadId, this.proposalId});
  final String? leadId, proposalId;
  @override
  State<ClientAccessActions> createState() => _ClientAccessActionsState();
}

class _ClientAccessActionsState extends State<ClientAccessActions> {
  bool _busy = false;
  Future<Map<String, dynamic>> _client() async {
    String? id;
    if (widget.proposalId != null) {
      final c = await SupaFlow.client
          .from('contract')
          .select('user_Id')
          .eq('proposal_id', widget.proposalId!)
          .limit(1)
          .maybeSingle();
      id = c?['user_Id'];
    }
    if (id != null)
      return SupaFlow.client
          .from('users')
          .select('id,email,name')
          .eq('id', id)
          .eq('profile_type', 'Cliente')
          .eq('is_deleted', false)
          .single();
    final lead = await SupaFlow.client
        .from('leads')
        .select('email')
        .eq('id', widget.leadId!)
        .single();
    return SupaFlow.client
        .from('users')
        .select('id,email,name')
        .eq('email', (lead['email'] as String).trim().toLowerCase())
        .eq('profile_type', 'Cliente')
        .eq('is_deleted', false)
        .single();
  }

  Future<void> _run(bool manual) async {
    if (_busy) return;
    setState(() => _busy = true);
    final password = TextEditingController();
    try {
      final c = await _client();
      if (!mounted) return;
      final form = GlobalKey<FormState>();
      final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
                  scrollable: true,
                  title: Text(manual
                      ? 'Definir senha do cliente'
                      : 'Reenviar acesso do cliente'),
                  content: Form(
                      key: form,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(
                            'Conta ${c['email']}. Esta ação substitui a senha e encerra as sessões existentes de todos os contratos desta conta.'),
                        if (manual)
                          TextFormField(
                              controller: password,
                              obscureText: true,
                              enableSuggestions: false,
                              autocorrect: false,
                              decoration: const InputDecoration(
                                  labelText: 'Nova senha'),
                              validator: (s) => s == null ||
                                      s.length < 12 ||
                                      s.length > 128 ||
                                      !RegExp(r'[A-Za-z]').hasMatch(s) ||
                                      !RegExp(r'[0-9]').hasMatch(s)
                                  ? 'Use 12 a 128 caracteres, letras e números.'
                                  : null),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Voltar')),
                    TextButton(
                        onPressed: () {
                          if (form.currentState!.validate())
                            Navigator.pop(ctx, true);
                        },
                        child: Text(manual
                            ? 'Salvar senha'
                            : 'Gerar senha e enviar e-mail'))
                  ]));
      if (ok != true) return;
      if (manual) {
        await SupaFlow.client.rpc('admin_set_client_password',
            params: {'p_user_id': c['id'], 'p_password': password.text});
      } else {
        final generated = await SupaFlow.client
            .rpc('admin_reset_client_password', params: {'p_user_id': c['id']});
        final sent = await sendCredentialsEmail(
            email: c['email'],
            password: generated.toString(),
            profileType: 'Cliente',
            name: c['name'] ?? 'Cliente');
        if (!sent) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('A senha foi renovada, mas o e-mail não foi enviado. Tente reenviar o acesso ou use Alterar senha manualmente.')));
          return;
        }
      }
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(manual
                ? 'Senha alterada. Informe a nova senha ao cliente por um canal seguro.'
                : 'Novo acesso enviado por e-mail.')));
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(e is PostgrestException
                ? e.message
                : 'Não foi possível atualizar o acesso do cliente.')));
    } finally {
      password.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!AccessControl.canDiscount(AccessControl.current))
      return const SizedBox.shrink();
    return Padding(
        padding: const EdgeInsets.all(16),
        child: AppCard(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
              const Text('Acesso do cliente',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              Wrap(spacing: 12, runSpacing: 12, children: [
                AppSecondaryButton(
                    label: _busy ? 'Aguarde…' : 'Reenviar cadastro e acesso',
                    icon: Icons.forward_to_inbox,
                    onPressed: _busy ? null : () => _run(false)),
                AppSecondaryButton(
                    label: 'Alterar senha manualmente',
                    icon: Icons.lock_reset,
                    onPressed: _busy ? null : () => _run(true))
              ]),
            ])));
  }
}
