import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flu_pos/presentation/app_language.dart';
import 'package:flu_pos/domain/pos.dart';
import 'package:flu_pos/application/register.dart';
import 'package:flu_pos/data/odoo.dart';
import 'package:flu_pos/data/odoo_sign_in.dart';

class ConnectionPage extends StatefulWidget {
  const ConnectionPage({super.key, required this.register});
  final Register register;
  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

class _ConnectionPageState extends State<ConnectionPage> {
  late final url = TextEditingController(
    text: widget.register.profile?['url'] as String? ?? '',
  );
  late final db = TextEditingController(
    text: widget.register.profile?['db'] as String? ?? '',
  );
  late final username = TextEditingController(
    text: widget.register.profile?['login'] as String? ?? '',
  );
  final password = TextEditingController();
  bool showPassword = false;
  List<String> databases = [];
  String? databaseMessage;

  Timer? databaseTimer;
  int lookupVersion = 0;
  bool discovering = false;

  void scheduleDiscovery(String value) {
    databaseTimer?.cancel();
    final version = ++lookupVersion;
    final uri = Uri.tryParse(value.trim());
    final valid =
        uri != null &&
        ['http', 'https'].contains(uri.scheme) &&
        uri.host.isNotEmpty;
    setState(() {
      databases = [];
      db.clear();
      databaseMessage = null;
      error = null;
      discovering = valid;
    });
    if (valid) {
      databaseTimer = Timer(
        const Duration(milliseconds: 550),
        () => discoverDatabases(value, version),
      );
    }
  }

  Future<void> discoverDatabases(String address, int version) async {
    OdooSignIn? connection;
    try {
      connection = OdooSignIn(address);
      final found = await connection.databases();
      if (!mounted || version != lookupVersion) return;
      setState(() {
        databases = found;
        if (found.length == 1) db.text = found.single;
        if (found.isEmpty) {
          databaseMessage =
              'Odoo no publicó bases de datos para esta dirección.';
        }
      });
    } catch (_) {
      if (!mounted || version != lookupVersion) return;
      setState(
        () => databaseMessage =
            'No se pudo consultar las bases. Revisa la URL e inténtalo de nuevo.',
      );
    } finally {
      connection?.close();
      if (mounted && version == lookupVersion) {
        setState(() => discovering = false);
      }
    }
  }

  final form = GlobalKey<FormState>();
  bool waiting = false;
  String? error;

  @override
  void dispose() {
    databaseTimer?.cancel();
    url.dispose();
    db.dispose();
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    if (waiting ||
        discovering ||
        db.text.isEmpty ||
        !form.currentState!.validate()) {
      return;
    }
    setState(() {
      waiting = true;
      showPassword = false;
      error = null;
    });
    Odoo? odoo;
    OdooSignIn? connection;
    var adopted = false;
    final loginName = username.text.trim();
    final loginPassword = password.text;
    try {
      connection = OdooSignIn(url.text);
      odoo = await connection.login(
        db.text.trim(),
        loginName,
        loginPassword,
        expectedUser: widget.register.profile?['uid'] as int?,
      );
      if (!mounted) return;
      password.clear();
      final choices = await widget.register.authenticate(odoo);
      final current = widget.register.catalog;
      final reconnecting = widget.register.requiresSignIn;
      if (!mounted) return;
      if (reconnecting &&
          current != null &&
          choices.any((choice) => choice['id'] == current.config)) {
        await widget.register.configure(
          odoo,
          current.config,
          username: loginName,
          password: loginPassword,
        );
        adopted = true;
        return;
      }
      final selected = await showModalBottomSheet<int>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(title: Text(context.tr('Puntos de venta'))),
              if (choices.isEmpty)
                ListTile(
                  title: Text(
                    context.tr(
                      'Tu cuenta no tiene puntos de venta disponibles.',
                    ),
                  ),
                ),
              for (final choice in choices)
                ListTile(
                  leading: const Icon(Icons.storefront_outlined),
                  title: Text(choice['name'] as String),
                  subtitle: Text(
                    context.tr(
                      relation(choice['current_session_id']) == null
                          ? 'Abre una sesión en Odoo'
                          : 'Sesión disponible',
                    ),
                  ),
                  onTap: () => Navigator.pop(context, choice['id']),
                ),
            ],
          ),
        ),
      );
      if (selected == null || !mounted) return;
      await widget.register.configure(
        odoo,
        selected,
        username: loginName,
        password: loginPassword,
      );
      adopted = true;
      if (current != null && !reconnecting && mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      connection?.close();
      if (!adopted) await odoo?.revokeAndClose();
      if (mounted) setState(() => waiting = false);
    }
  }

  Future<void> switchAccount() async {
    setState(() => waiting = true);
    try {
      await widget.register.signOut();
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => waiting = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: widget.register.catalog != null
        ? AppBar(title: Text(context.tr('Conexión con Odoo')))
        : null,
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(28),
            children: [
              Icon(
                Icons.point_of_sale_rounded,
                size: 44,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(height: 16),
              Text(
                'FluPos',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
              const SizedBox(height: 8),
              Text(
                context.tr(
                  widget.register.requiresSignIn
                      ? 'Vuelve a iniciar sesión en Odoo para continuar.'
                      : 'Conecta una caja de Odoo para descargar el catálogo.',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 28),
              Form(
                key: form,
                child: Column(
                  children: [
                    field(url, 'URL de Odoo', type: TextInputType.url),
                    if (discovering) const LinearProgressIndicator(),
                    if (databases.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: DropdownButtonFormField<String>(
                          key: ValueKey(databases),
                          initialValue: databases.contains(db.text)
                              ? db.text
                              : null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: context.tr('Bases disponibles'),
                          ),
                          items: [
                            for (final name in databases)
                              DropdownMenuItem(value: name, child: Text(name)),
                          ],
                          onChanged: waiting
                              ? null
                              : (name) {
                                  if (name != null) {
                                    setState(() => db.text = name);
                                  }
                                },
                        ),
                      ),
                    if (databaseMessage != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(context.tr(databaseMessage!)),
                      ),
                    if (widget.register.profile != null)
                      field(db, 'Base de datos'),
                    if (databaseMessage != null)
                      TextButton(
                        onPressed: () => scheduleDiscovery(url.text),
                        child: Text(context.tr('Volver a consultar')),
                      ),
                    field(
                      username,
                      'Usuario',
                      type: TextInputType.emailAddress,
                    ),
                    field(password, 'Contraseña', secret: true),
                  ],
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    context.tr(error!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              FilledButton.icon(
                onPressed: waiting || discovering || db.text.isEmpty
                    ? null
                    : connect,
                icon: const Icon(Icons.link),
                label: Text(
                  context.tr(waiting ? 'Conectando…' : 'Iniciar sesión'),
                ),
              ),
              if (widget.register.requiresSignIn)
                TextButton(
                  onPressed: waiting ? null : switchAccount,
                  child: Text(context.tr('Cambiar de cuenta o servidor')),
                ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget field(
    TextEditingController controller,
    String label, {
    bool secret = false,
    TextInputType? type,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: controller,
      obscureText: secret && !showPassword,
      keyboardType: type,
      autocorrect: false,
      enableSuggestions: false,
      enabled:
          !waiting &&
          (widget.register.profile == null ||
              (controller != url && controller != db)),
      onChanged: controller == url ? scheduleDiscovery : null,
      decoration: InputDecoration(
        labelText: context.tr(label),
        suffixIcon: secret
            ? IconButton(
                tooltip: context.tr(
                  showPassword ? 'Ocultar contraseña' : 'Mostrar contraseña',
                ),
                onPressed: waiting
                    ? null
                    : () => setState(() => showPassword = !showPassword),
                icon: Icon(
                  showPassword ? Icons.visibility_off : Icons.visibility,
                ),
              )
            : null,
      ),
      validator: (value) => value == null || value.trim().isEmpty
          ? context.tr('Campo obligatorio')
          : null,
    ),
  );
}
