# Gen::AttachmentEmitter -- the model methods of `has_one_attached :avatar`
# and `has_many_attached :photos` (docs/design.md D166). Each reads the
# attachment rows through Cybertrain::Storage (cybertrain/storage.rb); an
# assignment (`avatar = file`) is kept until the save, which attaches it
# (Model#save_attachments__storage), and a destroy purges the files
# (Model#purge_attachments__storage) unless `dependent: false`.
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
        end
        src
      end

      # The readers, writers and the two hooks.
      def self.methods(list)
        return "" if list.empty?

        src = +"\n"
        list.each do |a|
          if a.many
            src << "  def #{a.name} = Cybertrain::Storage::Attachments.new(base_model_name__sti, id, \"#{a.name}\")\n"
            src << "\n"
            src << "  def #{a.name}=(files)\n"
            src << "    @#{a.name}__attached = Cybertrain::Storage.pending_list(files)\n"
          else
            src << "  def #{a.name} = Cybertrain::Storage.one(base_model_name__sti, id, \"#{a.name}\")\n"
            src << "\n"
            src << "  def #{a.name}=(file)\n"
            src << "    @#{a.name}__attached = Cybertrain::Storage.pending_of(file)\n"
          end
          src << "    @#{a.name}__assigned = true\n"
          src << "  end\n"
          src << "\n"
        end
        src << "  def save_attachments__storage\n"
        list.each do |a|
          src << "    if @#{a.name}__assigned\n"
          src << "      @#{a.name}__assigned = false\n"
          src << "      Cybertrain::Storage.save_pending(base_model_name__sti, id, \"#{a.name}\", @#{a.name}__attached)\n"
          src << "      @#{a.name}__attached = Array.new(0) { Cybertrain::UploadedFile.blank }\n"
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
