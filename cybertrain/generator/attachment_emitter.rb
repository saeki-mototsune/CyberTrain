# Gen::AttachmentEmitter -- the model methods of `has_one_attached :avatar`
# and `has_many_attached :photos` (docs/design.md D166). Each reads the
# attachment rows through Cybertrain::Storage (cybertrain/storage.rb); an
# assignment (`avatar = file`) is kept until the save, which attaches it
# (Model#save_attachments__storage), and a destroy purges the files
# (Model#purge_attachments__storage) unless `dependent: false`.
# `with_attached_avatar` (D184) preloads the attachments of every record a
# relation loads, as `includes(:avatar_attachment)` does in Rails: the
# Relation's preload_association fills each record's list through
# `avatar_attachment_preload!`, which the reader then answers from.
module Cybertrain
  module Gen
    module AttachmentEmitter
      # The line at the top of the gen/models file: "" without attachments.
      def self.require_line(list)
        list.empty? ? "" : "require \"cybertrain/storage\"\n"
      end

      # The initialize lines: nothing assigned yet.
      def self.ivars(list)
        src = +""
        list.each do |a|
          src << "    @#{a.name}__attached = Array.new(0) { Cybertrain::UploadedFile.blank }\n"
          src << "    @#{a.name}__assigned = false\n"
          src << "    @#{a.name}__undone = nil\n"
          src << "    @#{a.name}__preloaded = Array.new(0) { Cybertrain::Storage::Attachment.none }\n"
          src << "    @#{a.name}__is_preloaded = false\n"
        end
        src
      end

      # Rails' association name behind an attachment: `avatar_attachment`,
      # `photos_attachments`.
      def self.association_name(a) = a.many ? "#{a.name}_attachments" : "#{a.name}_attachment"

      # The Relation's `with_attached_<name>` chain methods, `includes` in
      # Rails: each answers a copy, as TypedRelation's do.
      def self.relation_methods(list)
        src = +""
        src << "\n" unless list.empty?
        list.each do |a|
          name = association_name(a)
          src << "  def with_attached_#{a.name}\n"
          src << "    rel = chained__copy\n"
          src << "    rel.add_include(:#{name})\n"
          src << "    rel.add_included__calc([\"#{name}\"])\n"
          src << "    rel\n"
          src << "  end\n"
        end
        src
      end

      # The `when` arms of the Relation's preload_association: one query
      # per chunk of ids (Storage.attachments_by_record), each record given
      # its list.
      def self.preload_branches(list, text_key)
        src = +""
        list.each do |a|
          src << "    when :#{association_name(a)}\n"
          src << "      ids = Array.new(0) { #{text_key ? "\"\"" : "0"} }\n"
          src << "      records.each { |r| ids << r.id }\n"
          src << "      found = Cybertrain::Storage.attachments_by_record(records[0].base_model_name__sti, ids, \"#{a.name}\")\n"
          src << "      records.each do |r|\n"
          src << "        list = found[r.id.to_s]\n"
          src << "        r.#{association_name(a)}_preload!(list) unless list.nil?\n"
          src << "      end\n"
        end
        src
      end

      # The lines reset_association_caches (Model#reload) runs.
      def self.reset_lines(list)
        src = +""
        list.each { |a| src << "    @#{a.name}__is_preloaded = false\n" }
        src
      end

      # The arms of write_attribute (D185): `User.new(avatar: file)`,
      # `user.update(photos: files)`, a permitted params Hash holding the
      # upload or a direct upload's signed id; kept until the save as the
      # writer keeps it.
      def self.write_arms(list)
        src = +""
        list.each do |a|
          cast = a.many ? "attachables_of" : "attachable_of"
          src << "    when :#{a.name} then self.#{a.name} = Cybertrain::Storage.#{cast}(value)\n"
        end
        src
      end

      # The readers, writers and the two hooks.
      def self.methods(list)
        return "" if list.empty?

        src = +"\n"
        list.each do |a|
          if a.many
            src << "  def #{a.name}\n"
            src << "    if @#{a.name}__is_preloaded\n"
            src << "      return Cybertrain::Storage::Attachments.preloaded(base_model_name__sti, id, \"#{a.name}\", " \
                   "@#{a.name}__preloaded)\n"
            src << "    end\n"
            src << "\n"
            src << "    Cybertrain::Storage::Attachments.new(base_model_name__sti, id, \"#{a.name}\")\n"
            src << "  end\n"
            src << "\n"
            src << "  def #{a.name}=(files)\n"
            src << "    @#{a.name}__attached = Cybertrain::Storage.pending_list(files)\n"
          else
            src << "  def #{a.name}\n"
            src << "    if @#{a.name}__is_preloaded\n"
            src << "      return Cybertrain::Storage.preloaded_one(base_model_name__sti, id, \"#{a.name}\", " \
                   "@#{a.name}__preloaded)\n"
            src << "    end\n"
            src << "\n"
            src << "    Cybertrain::Storage.one(base_model_name__sti, id, \"#{a.name}\")\n"
            src << "  end\n"
            src << "\n"
            src << "  def #{a.name}=(file)\n"
            src << "    @#{a.name}__attached = Cybertrain::Storage.pending_of(file)\n"
          end
          src << "    @#{a.name}__assigned = true\n"
          src << "  end\n"
          src << "\n"
          src << "  def #{association_name(a)}_preload!(list)\n"
          src << "    @#{a.name}__preloaded = list\n"
          src << "    @#{a.name}__is_preloaded = true\n"
          src << "    nil\n"
          src << "  end\n"
          src << "\n"
          src << "  def self.with_attached_#{a.name} = all.with_attached_#{a.name}\n"
          src << "\n"
        end
        src << "  def save_attachments__storage\n"
        list.each do |a|
          src << "    if @#{a.name}__assigned\n"
          src << "      @#{a.name}__undone = @#{a.name}__attached if tracked__transaction?\n"
          src << "      @#{a.name}__assigned = false\n"
          src << "      Cybertrain::Storage.save_pending(base_model_name__sti, id, \"#{a.name}\", @#{a.name}__attached)\n"
          src << "      @#{a.name}__is_preloaded = false\n"
          src << "      @#{a.name}__attached = Array.new(0) { Cybertrain::UploadedFile.blank }\n"
          src << "    end\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def upload_attachments__storage\n"
        list.each do |a|
          src << "    Cybertrain::Storage::KeysInTransaction.upload_early(@#{a.name}__attached) if @#{a.name}__assigned\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def settle_attachments__storage(committed)\n"
        list.each do |a|
          src << "    files = @#{a.name}__undone\n"
          src << "    unless files.nil?\n"
          src << "      unless committed || @#{a.name}__assigned\n"
          src << "        @#{a.name}__attached = files\n"
          src << "        @#{a.name}__assigned = true\n"
          src << "      end\n"
          src << "      @#{a.name}__is_preloaded = false\n"
          src << "      @#{a.name}__undone = nil\n"
          src << "    end\n"
        end
        src << "    nil\n"
        src << "  end\n"
        purged = list.select { |a| a.purge }.map { |a| "\"#{a.name}\"" }
        unless purged.empty?
          src << "\n"
          src << "  def purge_attachments__storage\n"
          src << "    Cybertrain::Storage.purge_record(base_model_name__sti, id, [#{purged.join(", ")}])\n"
          src << "    nil\n"
          src << "  end\n"
        end
        src
      end

      # The names a template reads (call_view_method): every attachment;
      # a has_many answers its Array of attachments (`many_names`).
      def self.view_names(list) = list.map { |a| a.name }

      def self.many_names(list) = list.select { |a| a.many }.map { |a| a.name }
    end
  end
end
