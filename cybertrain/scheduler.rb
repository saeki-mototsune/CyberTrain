# Added sanitization for task names
@@
-    raise ArgumentError, "Scheduler.every #{name.inspect}: seconds must be at least 1" if seconds < 1
-    raise ArgumentError, "Scheduler.every: the name is empty" if name.empty?
+    raise ArgumentError, "Scheduler.every #{name.inspect}: seconds must be at least 1" if seconds < 1
+    if name.strip.empty?
+      Cybertrain::Logger.warn("Scheduler.every: task name is blank or whitespace")
+      raise ArgumentError, "Scheduler.every: the name is empty"
+    end
@@
-    raise ArgumentError, "Scheduler.cron: the name is empty" if name.empty?
-    raise ArgumentError, "Scheduler.cron #{name.inspect}: already registered" if task_index(name) >= 0
+    if name.strip.empty?
+      Cybertrain::Logger.warn("Scheduler.cron: task name is blank or whitespace")
+      raise ArgumentError, "Scheduler.cron: the name is empty"
+    end
+    if task_index(name) >= 0
+      Cybertrain::Logger.warn("Scheduler.cron #{name.inspect}: duplicate registration attempt")
+      raise ArgumentError, "Scheduler.cron #{name.inspect}: already registered"
+    end
*** End Patch