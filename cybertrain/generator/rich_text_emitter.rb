# Gen::RichTextEmitter -- the model methods of `has_rich_text :content`
# (docs/design.md D168). The reader loads the record's row once
# (Cybertrain::RichText.find_for, an empty body when there is none); the
# writer, and `content:` in new / update / assign_attributes, replace the
# body, which the save writes after the record's own row
# (Model#save_rich_texts__text); a destroy deletes the rows
# (Model#delete_rich_texts__text).
module Cybertrain
  module Gen
    module RichTextEmitter
      # The line at the top of the gen/models file: "" without one.
      def self.require_line(list)
        list.empty? ? "" : "require \"cybertrain/rich_text\"\n"
      end

      # The initialize lines: nothing read yet.
      def self.ivars(list)
        src = +""
        list.each do |a|
          src << "    @#{a.name}__rich = Cybertrain::RichText.new(Cybertrain::Model::NO_ATTRIBUTES)\n"
          src << "    @#{a.name}__read = false\n"
        end
        src
      end

      # The write_attribute arms.
      def self.write_arms(list)
        src = +""
        list.each { |a| src << "    when :#{a.name} then self.#{a.name} = Cybertrain::Cast.str(value)\n" }
        src
      end

      # The readers, writers and the two hooks.
      def self.methods(list)
        return "" if list.empty?

        src = +"\n"
        list.each do |a|
          src << "  def #{a.name}\n"
          src << "    unless @#{a.name}__read\n"
          src << "      @#{a.name}__rich = Cybertrain::RichText.find_for(base_model_name__sti, id, \"#{a.name}\")\n"
          src << "      @#{a.name}__read = true\n"
          src << "    end\n"
          src << "    @#{a.name}__rich\n"
          src << "  end\n"
          src << "\n"
          src << "  def #{a.name}=(html)\n"
          src << "    self.#{a.name}.assign_body__text(html.to_s)\n"
          src << "  end\n"
          src << "\n"
        end
        src << "  def save_rich_texts__text\n"
        list.each do |a|
          src << "    @#{a.name}__rich.save_for__text(base_model_name__sti, id, tracked__transaction?) if @#{a.name}__read\n"
        end
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def settle_rich_texts__text(committed)\n"
        list.each { |a| src << "    @#{a.name}__rich.settle__text(committed) if @#{a.name}__read\n" }
        src << "    nil\n"
        src << "  end\n"
        src << "\n"
        src << "  def delete_rich_texts__text\n"
        src << "    Cybertrain::RichText.delete_for(base_model_name__sti, id, [#{list.map { |a| "\"#{a.name}\"" }.join(", ")}])\n"
        list.each { |a| src << "    @#{a.name}__read = false\n" }
        src << "    nil\n"
        src << "  end\n"
        src
      end

      # The names a template reads (call_view_method).
      def self.view_names(list) = list.map { |a| a.name }
    end
  end
end
