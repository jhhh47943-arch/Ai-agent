import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScheduledTask {
  final String id;
  final String title;
  final String command;
  final int hour;
  final int minute;
  final bool enabled;
  final List<int> repeatDays;

  ScheduledTask({
    required this.id,
    required this.title,
    required this.command,
    required this.hour,
    required this.minute,
    this.enabled = true,
    this.repeatDays = const [],
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'command': command,
        'hour': hour,
        'minute': minute,
        'enabled': enabled,
        'repeatDays': repeatDays,
      };

  factory ScheduledTask.fromJson(Map<String, dynamic> json) => ScheduledTask(
        id: json['id'] as String,
        title: json['title'] as String,
        command: json['command'] as String,
        hour: json['hour'] as int,
        minute: json['minute'] as int,
        enabled: json['enabled'] as bool? ?? true,
        repeatDays: (json['repeatDays'] as List?)?.cast<int>() ?? [],
      );

  String get timeString =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  String get repeatString {
    if (repeatDays.isEmpty) return 'Once';
    if (repeatDays.length == 7) return 'Daily';
    final days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return repeatDays.map((d) => days[d]).join(', ');
  }
}

class ScheduledTaskService {
  static const String _key = 'scheduled_tasks';

  static Future<List<ScheduledTask>> loadTasks() async {
    final prefs = await SharedPreferences.getInstance();
    final json = prefs.getString(_key);
    if (json == null) return [];
    try {
      final list = jsonDecode(json) as List;
      return list.map((e) => ScheduledTask.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveTasks(List<ScheduledTask> tasks) async {
    final prefs = await SharedPreferences.getInstance();
    final json = jsonEncode(tasks.map((t) => t.toJson()).toList());
    await prefs.setString(_key, json);
  }

  static Future<void> addTask(ScheduledTask task) async {
    final tasks = await loadTasks();
    tasks.add(task);
    await saveTasks(tasks);
  }

  static Future<void> updateTask(ScheduledTask task) async {
    final tasks = await loadTasks();
    final index = tasks.indexWhere((t) => t.id == task.id);
    if (index != -1) {
      tasks[index] = task;
      await saveTasks(tasks);
    }
  }

  static Future<void> deleteTask(String id) async {
    final tasks = await loadTasks();
    tasks.removeWhere((t) => t.id == id);
    await saveTasks(tasks);
  }
}

class ScheduledTasksScreen extends StatefulWidget {
  final Function(String command)? onExecute;
  const ScheduledTasksScreen({super.key, this.onExecute});

  @override
  State<ScheduledTasksScreen> createState() => _ScheduledTasksScreenState();
}

class _ScheduledTasksScreenState extends State<ScheduledTasksScreen> {
  List<ScheduledTask> _tasks = [];

  @override
  void initState() {
    super.initState();
    _loadTasks();
  }

  Future<void> _loadTasks() async {
    final tasks = await ScheduledTaskService.loadTasks();
    if (mounted) setState(() => _tasks = tasks);
  }

  Future<void> _addTask() async {
    final result = await Navigator.push<ScheduledTask>(
      context,
      MaterialPageRoute(builder: (_) => const _EditTaskScreen()),
    );
    if (result != null) {
      await ScheduledTaskService.addTask(result);
      _loadTasks();
    }
  }

  Future<void> _editTask(ScheduledTask task) async {
    final result = await Navigator.push<ScheduledTask>(
      context,
      MaterialPageRoute(builder: (_) => _EditTaskScreen(task: task)),
    );
    if (result != null) {
      await ScheduledTaskService.updateTask(result);
      _loadTasks();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scheduled Tasks', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: _addTask,
        child: const Icon(Icons.add_rounded),
      ),
      body: _tasks.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.schedule_rounded, size: 64, color: Colors.grey[400]),
                  const SizedBox(height: 16),
                  Text(
                    'No scheduled tasks',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.grey[500] : Colors.grey[600],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Tasks can run automatically at set times',
                    style: TextStyle(fontSize: 13, color: Colors.grey[500]),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 80),
              itemCount: _tasks.length,
              itemBuilder: (context, index) {
                final task = _tasks[index];
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Theme.of(context).colorScheme.onSurface.withOpacity(0.08),
                    ),
                  ),
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    title: Text(
                      task.title,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          task.command,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Icon(Icons.access_time_rounded, size: 14, color: Theme.of(context).colorScheme.primary),
                            const SizedBox(width: 4),
                            Text(task.timeString, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                            const SizedBox(width: 12),
                            Icon(Icons.repeat_rounded, size: 14, color: Colors.grey[500]),
                            const SizedBox(width: 4),
                            Text(task.repeatString, style: TextStyle(fontSize: 12, color: Colors.grey[500])),
                          ],
                        ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: task.enabled,
                          onChanged: (val) {
                            final updated = ScheduledTask(
                              id: task.id,
                              title: task.title,
                              command: task.command,
                              hour: task.hour,
                              minute: task.minute,
                              enabled: val,
                              repeatDays: task.repeatDays,
                            );
                            ScheduledTaskService.updateTask(updated);
                            _loadTasks();
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline_rounded, size: 18),
                          color: Colors.redAccent,
                          onPressed: () async {
                            await ScheduledTaskService.deleteTask(task.id);
                            _loadTasks();
                          },
                        ),
                      ],
                    ),
                    onTap: () => _editTask(task),
                  ),
                );
              },
            ),
    );
  }
}

class _EditTaskScreen extends StatefulWidget {
  final ScheduledTask? task;
  const _EditTaskScreen({this.task});

  @override
  State<_EditTaskScreen> createState() => _EditTaskScreenState();
}

class _EditTaskScreenState extends State<_EditTaskScreen> {
  final _titleController = TextEditingController();
  final _commandController = TextEditingController();
  int _hour = 9;
  int _minute = 0;
  final List<int> _repeatDays = [];
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    if (widget.task != null) {
      _isEditing = true;
      _titleController.text = widget.task!.title;
      _commandController.text = widget.task!.command;
      _hour = widget.task!.hour;
      _minute = widget.task!.minute;
      _repeatDays.addAll(widget.task!.repeatDays);
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _commandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Task' : 'New Task', style: const TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          TextField(
            controller: _titleController,
            decoration: InputDecoration(
              labelText: 'Task name',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              prefixIcon: const Icon(Icons.label_outline_rounded),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _commandController,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: 'Command (e.g. Open YouTube)',
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
              prefixIcon: const Icon(Icons.terminal_rounded),
            ),
          ),
          const SizedBox(height: 24),
          Text('Time', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : Colors.black54)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _buildTimeDropdown('Hour', 0, 23, _hour, (v) => setState(() => _hour = v)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildTimeDropdown('Minute', 0, 59, _minute, (v) => setState(() => _minute = v)),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Text('Repeat', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: isDark ? Colors.white70 : Colors.black54)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: List.generate(7, (i) {
              final selected = _repeatDays.contains(i);
              return FilterChip(
                label: Text(days[i], style: const TextStyle(fontSize: 11)),
                selected: selected,
                onSelected: (val) {
                  setState(() {
                    if (val) {
                      _repeatDays.add(i);
                    } else {
                      _repeatDays.remove(i);
                    }
                  });
                },
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeDropdown(String label, int min, int max, int value, Function(int) onChanged) {
    return DropdownButtonFormField<int>(
      value: value,
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      ),
      items: List.generate(max - min + 1, (i) => min + i)
          .map((v) => DropdownMenuItem(value: v, child: Text(v.toString().padLeft(2, '0'))))
          .toList(),
      onChanged: (v) { if (v != null) onChanged(v); },
    );
  }

  void _save() {
    final title = _titleController.text.trim();
    final command = _commandController.text.trim();
    if (title.isEmpty || command.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please fill in all fields')),
      );
      return;
    }
    Navigator.pop(
      context,
      ScheduledTask(
        id: widget.task?.id ?? DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        command: command,
        hour: _hour,
        minute: _minute,
        enabled: widget.task?.enabled ?? true,
        repeatDays: _repeatDays,
      ),
    );
  }
}
